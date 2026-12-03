// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Único script del panel (la CSP no admite otros). Dos funciones:
//  - [data-refrescar]: vuelve a pedir el fragmento HTML (generado y escapado en el servidor)
//    cada data-cada segundos, solo mientras la pestaña está visible. Si la sesión caduca (401),
//    recarga para ir a la pantalla de entrada.
//  - ⌘K / Ctrl+K: lleva el foco a la búsqueda global.
"use strict";

(() => {
  const refrescar = async (zona) => {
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
      zona.innerHTML = html;
    } catch (_) { /* sin red: se reintenta en el siguiente ciclo */ }
  };

  document.querySelectorAll("[data-refrescar]").forEach((zona) => {
    const cada = Math.max(3, Number(zona.dataset.cada || 15)) * 1000;
    setInterval(() => refrescar(zona), cada);
  });
  document.addEventListener("visibilitychange", () => {
    if (!document.hidden) document.querySelectorAll("[data-refrescar]").forEach(refrescar);
  });

  document.addEventListener("keydown", (e) => {
    if ((e.metaKey || e.ctrlKey) && e.key.toLowerCase() === "k") {
      const q = document.getElementById("q");
      if (q) { e.preventDefault(); q.focus(); q.select(); }
    }
  });
})();
