# Despliegue en el VPS (S06)

Guía para poner la plataforma (`../compose.yml`) en un VPS con Debian 13, con nombre público y
certificado de Let's Encrypt. Todo lo de esta carpeta se ha probado en el Mac salvo lo que solo
existe en el VPS (marcado **sin probar** al final).

## Qué hay

| Fichero | Dónde se ejecuta | Qué hace |
|---|---|---|
| `preparar_vps.sh` | VPS, una vez, con `sudo` | Bastionado: SSH solo con clave y sin root, cortafuegos (22, 80, 443/tcp), actualizaciones de seguridad automáticas, Docker oficial, zona horaria |
| `generar_env.sh` | VPS, una vez | `.env` con claves aleatorias generadas en la propia máquina; activa `compose.vps.yml` |
| `desplegar.sh` | Mac, en cada versión | Copia `servidor/` con rsync (sin `.env` ni pruebas), construye la imagen allí y levanta la composición |
| `copia_seguridad.sh` | VPS, cada noche | `pg_dump` comprobado con `pg_restore --list`; conserva 14 días |
| `plataforma-copia.service`, `.timer`, `instalar_copias.sh` | VPS, una vez | Temporizador de systemd de la copia (03:15) |
| `restaurar_copia.sh` | VPS, si hace falta | Restaura una copia (pide confirmación) |
| `traer_copias.sh` | Mac, cuando se quiera | Segunda copia en el Mac, fuera de iCloud y del repositorio |
| `../compose.vps.yml` | VPS | IPv6 en la red de Caddy, para que vea la IP real de los clientes IPv6 |

## Pasos

Lo que hay que hacer a mano (cuentas, panel de OVH, DNS) va marcado con **(E)**; el resto se ejecuta por SSH.

1. **(E)** Contratar el VPS en OVHcloud (plan VPS-1, centro de datos en la UE, imagen **Debian 13**)
   y añadir en el pedido la clave pública SSH del Mac (`~/.ssh/id_ed25519_mac.pub`).
2. **(E)** En el DNS del dominio, crear el subdominio con un registro `A` a la IPv4 del VPS y, si
   OVH le asigna IPv6, un `AAAA`. Comprobar: `dig +short A <dominio>`.
3. **(E)** Añadir el VPS a `~/.ssh/config` del Mac:

   ```
   Host tfg-vps
     HostName <IPv4 del VPS>
     User debian
     IdentityFile ~/.ssh/id_ed25519_mac
     IdentitiesOnly yes
   ```

4. Bastionado (en una sesión SSH que se deja abierta hasta comprobar que se puede volver a entrar):

   ```bash
   scp servidor/despliegue/preparar_vps.sh tfg-vps:
   ssh tfg-vps 'sudo bash preparar_vps.sh'
   ssh tfg-vps 'sudo ufw status verbose; docker version --format "{{.Server.Version}}"'
   ```

5. Primera copia y `.env`:

   ```bash
   bash servidor/despliegue/desplegar.sh tfg-vps          # se para avisando de que falta .env
   ssh -t tfg-vps 'cd plataforma && bash despliegue/generar_env.sh <dominio>'
   ```

   **(E)** Guardar en el gestor de contraseñas la contraseña de los paneles que muestra.

6. Arranque y comprobación desde fuera (Caddy pide el certificado en el primer arranque):

   ```bash
   bash servidor/despliegue/desplegar.sh tfg-vps
   python3 servidor/comprobar_despliegue.py https://<dominio> --limites
   ```

7. Copias nocturnas:

   ```bash
   ssh -t tfg-vps 'cd plataforma && sudo bash despliegue/instalar_copias.sh'
   ```

8. App: poner `https://<dominio>` en `PLATAFORMA_URL` de `app/project.yml`, instalar en el iPhone,
   crear la cuenta en la bienvenida, activar el envío de métricas y hacer una búsqueda; **(E)**
   abrir `https://<dominio>/paneles/` y comprobar que aparece.

Actualizar a una versión nueva: `bash servidor/despliegue/desplegar.sh tfg-vps` (las migraciones se
aplican solas). Crear un escenario de evaluación:

```bash
ssh tfg-vps 'cd plataforma && docker compose --env-file .env run --rm migraciones python -m plataforma.escenarios crear "gafas sobre la mesa"'
```

## Decisiones

| Decisión | Motivo |
|---|---|
| Debian 13 y Docker del repositorio oficial de Docker | Base estable con actualizaciones de seguridad; las versiones de Docker de Debian van por detrás de lo que usa `compose.yml` (`start_interval`, `--wait`) |
| SSH solo con clave, sin root, `MaxAuthTries 3`; la configuración se valida con `sshd -t` antes de recargar | Sin contraseñas no hay ataque de diccionario; validar evita quedarse sin acceso |
| Sin fail2ban; `ufw limit` en el 22 | Con solo claves, los intentos por fuerza bruta no pueden tener éxito y fail2ban solo añadiría un servicio más; el límite de ufw frena el ruido |
| Puertos abiertos: 22, 80 y 443/tcp | 80 lo necesita Let's Encrypt (y redirige a HTTPS); sin HTTP/3 no hace falta 443/udp |
| Actualizaciones automáticas de Debian y Docker con reinicio a las 04:30 | Los parches de seguridad no esperan a nadie; los contenedores vuelven solos (`restart: unless-stopped`) |
| Desplegar con rsync desde el Mac, sin clonar el repositorio en el VPS | El repositorio es privado hasta el depósito: el VPS no guarda credenciales de GitHub |
| Secretos generados en el VPS, `.env` con permisos 600 que no sale de él | Ninguna clave pasa por el Mac, por el chat ni por git |
| Copia lógica con `pg_dump` cada noche, comprobada antes de borrar las viejas, 14 días | Restaurable en cualquier PostgreSQL ≥ 18; una copia rota no sustituye a las buenas. Las copias tienen emails: plazo corto (apartado 4.1.5) |
| Segunda copia en el Mac, a mano, fuera de iCloud | Coste 0; la copia de pago del proveedor no hace falta para un servicio de evaluación |
| IPv6 en la red `frontal` (`compose.vps.yml`, activado desde el `.env` con `COMPOSE_FILE`) | Sin ella, Docker entrega las conexiones IPv6 con la IP de su pasarela y todos esos clientes compartirían el límite por IP |

## Limitaciones y lo que queda sin probar

- **Sin probar hasta tener el VPS:** `preparar_vps.sh` (cortafuegos, SSH, actualizaciones),
  Let's Encrypt, la IP real del cliente con IPv4 e IPv6 en Linux, el temporizador de systemd y
  `desplegar.sh`/`traer_copias.sh` contra una máquina remota. En el Mac se han probado
  `generar_env.sh`, la composición con `compose.vps.yml` (IPv6 incluida), 24 de 24 comprobaciones de
  `comprobar_despliegue.py`, la copia, la restauración (la cuenta vuelve y se puede iniciar sesión
  con el usuario restringido de la API) y que una copia fallida no deja fichero.
- Docker abre los puertos que publica por delante de ufw. Solo Caddy publica (80 y 443) y
  `comprobar_despliegue.py` verifica desde fuera que 5432, 3000 y 8000 están cerrados.
- Pertenecer al grupo `docker` equivale a ser root; solo lo tiene el único usuario que entra.
- Las copias en el VPS están en el mismo disco que los datos: si se pierde la máquina, solo queda
  la última copia traída al Mac.
- El inicio de sesión de Grafana está expuesto a Internet sin segundo factor (ver S05).
- Los registros de acceso con IP aún no caducan a los 30 días: tarea S09.
