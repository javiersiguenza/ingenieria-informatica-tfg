// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Único script del panel (la CSP no admite otros ni código en línea). Sin bibliotecas.
//
//  - Canal en directo (Server-Sent Events, /f/vivo): el servidor envía cada 2 s las cifras,
//    la CPU y la memoria, y la actividad nueva. Con eso:
//      [data-v="k.busquedas_hoy"]   cifras que cuentan hasta el valor nuevo y destellan;
//      [data-grafica="cpu"]         gráficas que avanzan (los últimos 3 minutos);
//      [data-barra="mem_pct"]       barras que crecen o menguan;
//      [data-anillo="k.validas"]    anillos de progreso;
//      [data-servicio="API"]        estado y milisegundos de cada servicio;
//      [data-actividad]             lista de actividad que entra deslizándose;
//      avisos emergentes con cada búsqueda, cuenta o instalación nueva, en cualquier página.
//  - [data-refrescar]: fragmentos HTML (generados y escapados en el servidor) que se vuelven a
//    pedir cada data-cada segundos o al llegar actividad de un tipo de data-al.
//  - Latido: si el usuario mueve el ratón o teclea, se avisa al servidor una vez por minuto
//    (renueva la sesión). Una pestaña abierta sin tocar no la mantiene viva.
//  - ⌘K / Ctrl+K: lleva el foco a la búsqueda global.
//
// Nada de lo que llega por el canal se inserta como HTML: los textos van con textContent.
// Con «Reducir movimiento» los valores cambian sin animación.
"use strict";

(() => {
  const cuerpo = document.body;
  const P = cuerpo.dataset.prefijo || "";
  const quieto = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
  const fmt = new Intl.NumberFormat("es-ES", { maximumFractionDigits: 1 });
  let cargado = false;

  const valorEn = (datos, ruta) =>
    ruta.split(".").reduce((o, k) => (o == null ? undefined : o[k]), datos);

  const hace = (iso) => {
    if (!iso) return "nunca";
    const s = (Date.now() - new Date(iso).getTime()) / 1000;
    if (s < 60) return "hace un momento";
    if (s < 3600) return `hace ${Math.floor(s / 60)} min`;
    if (s < 86400) return `hace ${Math.floor(s / 3600)} h`;
    return `hace ${Math.floor(s / 86400)} d`;
  };

  const bytes = (n) => {
    const u = ["B", "kB", "MB", "GB", "TB"];
    let i = 0;
    while (n >= 1024 && i < u.length - 1) { n /= 1024; i += 1; }
    return `${fmt.format(n)} ${u[i]}`;
  };

  const formatear = (v, tipo) => {
    if (v == null) return "—";
    if (tipo === "pct") return `${fmt.format(v)} %`;
    if (tipo === "bytes") return bytes(v);
    if (tipo === "hace") return hace(v);
    return fmt.format(v);
  };

  const reiniciar = (el, clase) => {
    el.classList.remove(clase);
    void el.offsetWidth; // fuerza a que la animación vuelva a empezar
    el.classList.add(clase);
  };

  // ------------------------------------------------------------------ cifras animadas
  const contar = (el, desde, hasta, tipo) => {
    if (quieto || typeof desde !== "number" || typeof hasta !== "number") {
      el.textContent = formatear(hasta, tipo);
      return;
    }
    const inicio = performance.now();
    const entero = Number.isInteger(hasta) && Number.isInteger(desde);
    const paso = (ahora) => {
      const f = Math.min(1, (ahora - inicio) / 700);
      const v = desde + (hasta - desde) * (1 - Math.pow(1 - f, 3));
      el.textContent = formatear(entero ? Math.round(v) : v, tipo);
      if (f < 1) requestAnimationFrame(paso);
    };
    requestAnimationFrame(paso);
  };

  const cifras = (datos) => {
    document.querySelectorAll("[data-v]").forEach((el) => {
      const nuevo = valorEn(datos, el.dataset.v);
      if (nuevo === undefined) return;
      const tipo = el.dataset.formato || "num";
      const previo = el.dataset.actual === undefined ? undefined : JSON.parse(el.dataset.actual);
      el.dataset.actual = JSON.stringify(nuevo);
      if (tipo === "hace" || previo === undefined || previo === nuevo) {
        el.textContent = formatear(nuevo, tipo);
        return;
      }
      contar(el, previo, nuevo, tipo);
      if (el.dataset.destello !== undefined) {
        reiniciar(el, "destello");
        const caja = el.closest(".kpi");
        if (caja) reiniciar(caja, "destello");
      }
    });
    document.querySelectorAll("[data-barra]").forEach((el) => {
      const v = valorEn(datos, el.dataset.barra);
      if (typeof v !== "number") return;
      el.style.width = `${Math.max(0, Math.min(100, v))}%`; // CSSOM: lo permite la CSP
      el.dataset.nivel = v >= Number(el.dataset.alto || 90) ? "alto"
        : v >= Number(el.dataset.medio || 70) ? "medio" : "bajo";
    });
    document.querySelectorAll("[data-anillo]").forEach((el) => {
      const v = valorEn(datos, el.dataset.anillo);
      if (typeof v !== "number") return;
      const c = 2 * Math.PI * 42;
      const f = Math.min(1, v / Number(el.dataset.objetivo || 1));
      el.setAttribute("stroke-dasharray", `${(c * f).toFixed(1)} ${c.toFixed(1)}`);
    });
  };

  // ------------------------------------------------------------------ gráficas vivas
  const series = {};
  const PUNTOS = 90; // 3 minutos a un dato cada 2 s
  const ANCHO = 300;
  const ALTO = 80;

  const dibujar = (svg, valores) => {
    const max = Number(svg.dataset.max || 100);
    // Mientras no hay 3 minutos de datos la línea se estira a todo el ancho: así la gráfica
    // no aparece vacía al abrir la página. Con un único dato, una línea plana.
    const vals = valores.length === 1 ? [valores[0], valores[0]] : valores;
    const paso = ANCHO / (vals.length - 1);
    const pts = vals.map((v, i) =>
      [i * paso, ALTO - 4 - (Math.min(v, max) / max) * (ALTO - 12)]);
    const linea = pts.map(([x, y]) => `${x.toFixed(1)},${y.toFixed(1)}`).join(" ");
    const [ux, uy] = pts[pts.length - 1];
    svg.querySelector(".vivo-linea").setAttribute("points", linea);
    svg.querySelector(".vivo-area").setAttribute(
      "points", `${pts[0][0].toFixed(1)},${ALTO} ${linea} ${ux.toFixed(1)},${ALTO}`);
    for (const c of svg.querySelectorAll(".vivo-punto, .vivo-halo")) {
      c.setAttribute("cx", ux.toFixed(1));
      c.setAttribute("cy", uy.toFixed(1));
    }
    const halo = svg.querySelector(".vivo-halo");
    if (halo && !quieto) reiniciar(halo, "late");
  };

  const graficas = (datos) => {
    document.querySelectorAll("[data-grafica]").forEach((svg) => {
      const clave = svg.dataset.grafica;
      const v = valorEn(datos, clave);
      if (typeof v !== "number") return;
      const s = (series[clave] = series[clave] || []);
      s.push(v);
      if (s.length > PUNTOS) s.shift();
      dibujar(svg, s);
    });
  };

  // ------------------------------------------------------------------ servicios
  const servicios = (lista) => {
    for (const s of lista) {
      const li = document.querySelector(`[data-servicio="${CSS.escape(s.nombre)}"]`);
      if (!li) continue;
      li.classList.remove("ok", "caido", "sin_vigilar");
      li.classList.add(s.estado);
      const ms = li.querySelector("[data-ms]");
      if (ms && s.ms != null) ms.textContent = `${s.ms} ms`;
      const latido = li.querySelector(".latido");
      if (latido && !quieto) reiniciar(latido, "late");
    }
  };

  // ------------------------------------------------------------------ actividad y avisos
  const vistos = new Set();
  const ETIQUETAS = {
    busqueda: "Búsqueda", cuenta: "Cuenta", instalacion: "Instalación",
    sesion: "Sesión", panel: "Panel",
  };

  const fila = (a, etiqueta = "li") => {
    const li = document.createElement(etiqueta);
    li.className = `act act-${a.tipo}`;
    li.dataset.clave = a.clave;
    const marca = document.createElement("span");
    marca.className = "act-marca";
    marca.textContent = ETIQUETAS[a.tipo] || a.tipo;
    const texto = document.createElement(a.enlace ? "a" : "span");
    texto.className = "act-texto";
    texto.textContent = a.texto;
    if (a.enlace) texto.href = a.enlace;
    const cuando = document.createElement("time");
    cuando.className = "act-cuando";
    cuando.dateTime = a.momento;
    cuando.textContent = hace(a.momento);
    li.append(marca, texto, cuando);
    return li;
  };

  const avisar = (a) => {
    const caja = document.querySelector("[data-avisos]");
    if (!caja || !["busqueda", "cuenta", "instalacion"].includes(a.tipo)) return;
    const aviso = fila(a, "div");
    aviso.classList.add("aviso-vivo");
    caja.prepend(aviso);
    while (caja.children.length > 3) caja.lastElementChild.remove();
    setTimeout(() => {
      aviso.classList.add("saliendo");
      setTimeout(() => aviso.remove(), 400);
    }, 6000);
  };

  const actividad = (lista) => {
    for (const a of lista) {
      if (vistos.has(a.clave)) continue;
      vistos.add(a.clave);
      document.querySelectorAll("[data-actividad]").forEach((ol) => {
        ol.querySelector(".vacio")?.remove();
        const li = fila(a);
        li.classList.add("nuevo");
        ol.prepend(li);
        while (ol.children.length > Number(ol.dataset.max || 12)) ol.lastElementChild.remove();
      });
      if (cargado) avisar(a);
      document.querySelectorAll("[data-refrescar][data-al]").forEach((zona) => {
        if (zona.dataset.al.split(" ").includes(a.tipo)) refrescar(zona);
      });
    }
  };
  document.querySelectorAll("[data-actividad] [data-clave]").forEach((li) => vistos.add(li.dataset.clave));

  // ------------------------------------------------------------------ indicador y reloj
  const estado = (texto, clase) => {
    document.querySelectorAll("[data-en-vivo]").forEach((el) => {
      el.dataset.estado = clase;
      const t = el.querySelector("[data-en-vivo-texto]");
      if (t) t.textContent = texto;
    });
  };

  const reloj = () => {
    const ahora = new Date();
    const hora = ahora.toLocaleTimeString("es-ES", { hour: "2-digit", minute: "2-digit", second: "2-digit" });
    document.querySelectorAll("[data-reloj]").forEach((el) => { el.textContent = hora; });
    document.querySelectorAll(".act-cuando[datetime]").forEach((t) => { t.textContent = hace(t.dateTime); });
  };
  setInterval(reloj, 1000);
  reloj();

  // ------------------------------------------------------------------ canal en directo
  const conectar = () => {
    if (!cuerpo.dataset.vivo || !window.EventSource) return;
    const fuente = new EventSource(cuerpo.dataset.vivo);
    estado("Conectando…", "conectando");
    fuente.addEventListener("hola", () => estado("En directo", "vivo"));
    fuente.addEventListener("pulso", (e) => {
      const datos = JSON.parse(e.data);
      cifras(datos);
      graficas(datos);
      estado("En directo", "vivo");
    });
    fuente.addEventListener("actividad", (e) => actividad(JSON.parse(e.data)));
    fuente.addEventListener("servicios", (e) => servicios(JSON.parse(e.data)));
    fuente.addEventListener("fin", (e) => {
      fuente.close();
      if (JSON.parse(e.data).motivo === "sesion") { location.reload(); return; }
      conectar(); // cada 15 min: se vuelve a comprobar la cookie
    });
    fuente.onerror = () => estado("Reconectando…", "caido");
  };
  // La primera tanda (lo de los últimos segundos antes de conectar) no lanza avisos.
  setTimeout(() => { cargado = true; }, 4000);
  conectar();

  // ------------------------------------------------------------------ fragmentos
  async function refrescar(zona) {
    if (document.hidden) return;
    try {
      const r = await fetch(zona.dataset.refrescar, {
        headers: { "X-Fragmento": "1" }, credentials: "same-origin", cache: "no-store",
      });
      if (r.status === 401) { location.reload(); return; }
      if (!r.ok) return;
      const html = await r.text();
      // No se sustituye mientras alguien escribe o tiene abierto un formulario dentro.
      if (zona.contains(document.activeElement) && document.activeElement !== document.body) return;
      if (zona.querySelector("details[open]")) return;
      const antes = zona.querySelector("li a")?.getAttribute("href");
      zona.innerHTML = html;
      const primera = zona.querySelector("li");
      if (primera && antes && primera.querySelector("a")?.getAttribute("href") !== antes) {
        primera.classList.add("nuevo");
      }
    } catch (_) { /* sin red: se reintenta en el siguiente ciclo */ }
  }

  document.querySelectorAll("[data-refrescar]").forEach((zona) => {
    const cada = Math.max(3, Number(zona.dataset.cada || 15)) * 1000;
    setInterval(() => refrescar(zona), cada);
  });
  document.addEventListener("visibilitychange", () => {
    if (!document.hidden) document.querySelectorAll("[data-refrescar]").forEach(refrescar);
  });

  // ------------------------------------------------------------------ latido de actividad
  let activo = false;
  for (const t of ["pointermove", "keydown", "scroll", "touchstart"]) {
    document.addEventListener(t, () => { activo = true; }, { passive: true });
  }
  setInterval(async () => {
    if (!activo || !cuerpo.dataset.vivo) return;
    activo = false;
    try {
      const r = await fetch(`${P}/f/latido`, { credentials: "same-origin", cache: "no-store" });
      if (r.status === 401) location.reload();
    } catch (_) { /* sin red */ }
  }, 60000);

  // ------------------------------------------------------------------ ⌘K
  document.addEventListener("keydown", (e) => {
    if ((e.metaKey || e.ctrlKey) && e.key.toLowerCase() === "k") {
      const q = document.getElementById("q");
      if (q) { e.preventDefault(); q.focus(); q.select(); }
    }
  });
})();
