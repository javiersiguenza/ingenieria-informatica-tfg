# Despliegue en el VPS (S06)

Plataforma en `https://tfg.javiersiguenza.com`: VPS-1 de OVHcloud con Debian 13, certificado de
Let's Encrypt y proxy de Cloudflare delante. Al subir a `main` cambios de `servidor/`, GitHub
Actions pasa las pruebas y, si salen bien, despliega (`.github/workflows/servidor.yml`).

## Qué hay

| Fichero | Dónde se ejecuta | Qué hace |
|---|---|---|
| `preparar_vps.sh` | VPS, una vez, con `sudo` | Bastionado: SSH solo con clave y sin root, cortafuegos (22, 80, 443/tcp), actualizaciones de seguridad automáticas, Docker oficial, zona horaria |
| `generar_env.sh` | VPS, una vez | `.env` con claves aleatorias generadas en la propia máquina; activa `compose.vps.yml` |
| `recibir_despliegue.sh` | VPS (`/usr/local/bin`, de root) | Recibe la versión, copia la base de datos, sustituye los ficheros, arranca y, si falla, vuelve a la anterior. Apunta cada despliegue en `despliegues.jsonl`. Es lo único que puede ejecutar la clave de GitHub. Si cambia, hay que reinstalarlo a mano |
| `desplegar.sh` | Mac | Despliegue manual del último commit por el mismo receptor |
| `copia_seguridad.sh` | VPS, cada noche | `pg_dump` comprobado con `pg_restore --list` y restaurado de prueba en una base de datos aparte; apunta el resultado para el panel; conserva 14 días |
| `plataforma-copia.service`, `.timer`, `instalar_copias.sh` | VPS, una vez | Temporizador de systemd de la copia (03:15) |
| `instalar_operaciones.sh`, `plataforma-copia-pedida.path`, `.service` | VPS, una vez, con `sudo` | Carpetas `/var/lib/plataforma/estado` y `peticiones`, copia pedida desde el panel y `recibir_despliegue.sh` reinstalado (A07) |
| `restaurar_copia.sh` | VPS, si hace falta | Restaura una copia (pide confirmación) |
| `traer_copias.sh` | Mac, cuando se quiera | Segunda copia en el Mac, fuera de iCloud y del repositorio |
| `solo_cloudflare.sh`, `solo-cloudflare.service` | VPS (`/usr/local/sbin`, systemd) | 80 y 443 solo desde las redes de Cloudflare; `abrir` lo deshace. Si cambian las redes: aquí y en el `Caddyfile`, y reinstalarlo a mano |
| `conservacion.sh`, `plataforma-conservacion.service`, `.timer`, `journald-conservacion.conf`, `instalar_conservacion.sh` | VPS (`/usr/local/sbin`, systemd), cada día a las 03:45 | Borra los registros con IP antes de 30 días y comprueba los plazos (S09). Si cambian, hay que reinstalarlos a mano |
| `purgar_metricas.sh` | VPS, una vez, al cerrar la evaluación | Cierra la recepción, guarda los agregados, borra las métricas y sustituye las copias (S09; pide confirmación) |
| `../compose.vps.yml` | VPS | IPv6 en la red de Caddy, para que vea la IP real de los clientes IPv6, y registros en journald |

## Pasos

Lo que hay que hacer a mano (cuentas, panel de OVH, DNS) va marcado con **(E)**; el resto se ejecuta por SSH.

1. **(E)** Contratar el VPS en OVHcloud (plan VPS-1, centro de datos en la UE, imagen **Debian 13**)
   y añadir en el pedido la clave pública SSH del Mac (`~/.ssh/id_ed25519_mac.pub`).
2. **(E)** En Cloudflare, registro `A` del subdominio a la IPv4 del VPS, primero como «Solo DNS»
   (para el certificado y la línea base) y al final con el proxy activado y el modo SSL/TLS
   **Full (strict)**. Con «Flexible» habría un bucle de redirecciones.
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

5. Receptor, `.env` y clave de despliegue:

   ```bash
   scp servidor/despliegue/{recibir_despliegue,generar_env}.sh tfg-vps:
   ssh tfg-vps 'sudo install -o root -g root -m 755 recibir_despliegue.sh /usr/local/bin/'
   ssh tfg-vps 'cd plataforma && bash ../generar_env.sh <dominio>'
   ```

   La clave pública de GitHub va en `authorized_keys` precedida de
   `restrict,command="/usr/local/bin/recibir_despliegue.sh"`. En el repositorio: entorno `produccion`
   limitado a `main` con los secretos `VPS_CLAVE_SSH`, `VPS_KNOWN_HOSTS` y `VPS_DESTINO`, y las
   variables `DOMINIO` y `CLOUDFLARE` (1 = comprobar también a través del proxy).

6. Arranque y comprobación desde fuera (Caddy pide el certificado en el primer arranque):

   ```bash
   bash servidor/despliegue/desplegar.sh tfg-vps
   python3 servidor/comprobar_despliegue.py https://<dominio> --limites
   ```

7. Copias nocturnas:

   ```bash
   ssh -t tfg-vps 'cd plataforma && sudo bash despliegue/instalar_copias.sh'
   ```

8. Caducidad de los registros:

   ```bash
   ssh -t tfg-vps 'cd plataforma && sudo bash despliegue/instalar_conservacion.sh'
   ```

9. App: poner `https://<dominio>` en `PLATAFORMA_URL` de `app/project.yml`, instalar en el iPhone,
   crear la cuenta en la bienvenida, activar el envío de métricas y hacer una búsqueda; **(E)**
   abrir `https://<dominio>/paneles/` y comprobar que aparece.

Actualizar a una versión nueva: `bash servidor/despliegue/desplegar.sh tfg-vps` (las migraciones se
aplican solas). Crear un escenario de evaluación:

```bash
ssh tfg-vps 'cd plataforma && docker compose --env-file .env run --rm migraciones python -m plataforma.escenarios crear "gafas sobre la mesa"'
```

Escenarios creados en el VPS el 2026-11-29 para V05 (D17), uno por condición; la ubicación de cada
intento la recoge la hoja del sorteo, no el escenario:

| id | Escenario |
|---|---|
| 1 | V05 · guiado de la app |
| 2 | V05 · descripción puntual |
| 3 | V05 · objetos parecidos, con comprobación |
| 4 | V05 · objetos parecidos, sin comprobación |

No hay orden para borrarlos ni renombrarlos: si hiciera falta, con `psql` y solo mientras no tengan
búsquedas.

Cierre de la evaluación (no se puede deshacer; antes, analizar los resultados):

```bash
ssh -t tfg-vps 'cd plataforma && bash despliegue/purgar_metricas.sh'
bash servidor/despliegue/traer_copias.sh tfg-vps
```

## Decisiones

| Decisión | Motivo |
|---|---|
| Debian 13 y Docker del repositorio oficial de Docker | Base estable con actualizaciones de seguridad; las versiones de Docker de Debian van por detrás de lo que usa `compose.yml` (`start_interval`, `--wait`) |
| SSH solo con clave, sin root, `MaxAuthTries 3`; la configuración se valida con `sshd -t` antes de recargar | Sin contraseñas no hay ataque de diccionario; validar evita quedarse sin acceso |
| Sin fail2ban; `ufw limit` en el 22 | Con solo claves, los intentos por fuerza bruta no pueden tener éxito y fail2ban solo añadiría un servicio más; el límite de ufw frena el ruido |
| Puertos abiertos: 22, 80 y 443/tcp | 80 lo necesita Let's Encrypt (y redirige a HTTPS); sin HTTP/3 no hace falta 443/udp |
| Actualizaciones automáticas de Debian y Docker con reinicio a las 04:30 | Los parches de seguridad no esperan a nadie; los contenedores vuelven solos (`restart: unless-stopped`) |
| Autodespliegue por SSH con clave restringida; el VPS no clona el repositorio | El VPS no guarda credenciales de GitHub y la clave no da consola. Aun así, quien pueda subir a `main` ejecuta código en el servidor |
| Solo las redes de Cloudflare pueden decir la IP del cliente (`CF-Connecting-IP`) | Con el proxy, sin esto todos compartirían el límite por IP; y fuera de esas redes la cabecera se ignora |
| Secretos generados en el VPS, `.env` con permisos 600 que no sale de él | Ninguna clave pasa por el Mac, por el chat ni por git |
| Copia lógica con `pg_dump` cada noche, comprobada antes de borrar las viejas, 14 días | Restaurable en cualquier PostgreSQL ≥ 18; una copia rota no sustituye a las buenas. Las copias tienen emails: plazo corto (apartado 4.1.5) |
| Registros en journald en vez de la rotación propia de Caddy | Un solo plazo para Caddy, Grafana, SSH y cortafuegos; `json-file` solo limita el tamaño |
| Segunda copia en el Mac, a mano, fuera de iCloud | Coste 0; la copia diaria que OVHcloud incluye en el plan la complementa |
| IPv6 en la red `frontal` (`compose.vps.yml`, activado desde el `.env` con `COMPOSE_FILE`) | Sin ella, Docker entrega las conexiones IPv6 con la IP de su pasarela y todos esos clientes compartirían el límite por IP |

## Limitaciones y lo que queda sin probar

- Probado el 2026-11-23 en el VPS: bastionado, Let's Encrypt, 28 de 28 comprobaciones entrando
  directamente, IP real por IPv4, cabeceras falsas, copia nocturna instalada, `traer_copias.sh`,
  autodespliegue y vuelta atrás con una versión que no arranca.
- **Sin probar:** IPv6 desde una red externa, la restauración en el VPS, la renovación del
  certificado detrás del proxy y el reinicio automático por actualizaciones.
- Cloudflare descifra el tráfico: ve contraseñas, emails, tokens e IP. Es un encargado del
  tratamiento y hay que declararlo (apartado 4.1.5 y texto informativo, D16).
- Si Cloudflare añade redes, las peticiones que lleguen por ellas se rechazarían hasta actualizarlas.
- Docker abre los puertos que publica por delante de ufw. Solo Caddy publica (80 y 443) y
  `comprobar_despliegue.py` verifica desde fuera que 5432, 3000 y 8000 están cerrados.
- Pertenecer al grupo `docker` equivale a ser root; solo lo tiene el único usuario que entra.
- Las copias en el VPS están en el mismo disco que los datos: si se pierde la máquina, solo queda
  la última copia traída al Mac.
- El inicio de sesión de Grafana está expuesto a Internet sin segundo factor (ver S05).
- Si alguien inunda los registros, journald descarta líneas o borra antes las antiguas (tope de 1 GB);
  nunca las conserva más.
- `conservacion.sh` deja la unidad en error si algo está fuera de plazo, pero no avisa por correo:
  mirarlo con `systemctl --failed`.
