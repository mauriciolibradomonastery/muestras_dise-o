// =====================================================================
// SERVICE WORKER · Panel de Control instalable
// ---------------------------------------------------------------------
//   · No guarda NADA en el equipo: ni páginas ni datos. Todo va a la red,
//     así siempre se ve lo último publicado.
//   · Solo actúa en las páginas del panel (menú, login e informes) para
//     mostrar un aviso claro cuando no hay internet. Las demás páginas
//     (patronaje, producción, auditorías…) funcionan igual que siempre.
// =====================================================================
const BASE = new URL('./', self.location.href).pathname;

const SIN_CONEXION = `<!DOCTYPE html><html lang="es"><head><meta charset="UTF-8">
<meta name="viewport" content="width=device-width, initial-scale=1"><title>Sin conexión · Monastery</title>
<style>body{background:#131313;color:#f0f0f0;font-family:'Segoe UI',Tahoma,sans-serif;margin:0;min-height:100vh;
display:flex;align-items:center;justify-content:center;text-align:center;padding:24px;box-sizing:border-box}
div{max-width:360px}h1{font-size:22px;margin:0 0 8px}p{color:#aaa;font-size:15px;line-height:1.5}
button{margin-top:12px;background:#0078D4;color:#fff;border:0;padding:12px 22px;border-radius:8px;font:600 15px inherit;cursor:pointer}</style>
</head><body><div><h1>Sin conexión a internet</h1>
<p>El panel muestra datos en vivo y necesita internet. Revisa tu conexión y vuelve a intentar.</p>
<button onclick="location.reload()">Reintentar</button></div></body></html>`;

function esDelPanel(url) {
    if (url.origin !== self.location.origin || !url.pathname.startsWith(BASE)) return false;
    const ruta = url.pathname.slice(BASE.length);
    return ['', 'index.html', 'menu.html'].includes(ruta) || ruta.startsWith('informes/');
}

self.addEventListener('install', () => self.skipWaiting());
self.addEventListener('activate', (e) => e.waitUntil(self.clients.claim()));

self.addEventListener('fetch', (e) => {
    if (e.request.mode !== 'navigate' || !esDelPanel(new URL(e.request.url))) return;
    e.respondWith(fetch(e.request).catch(() => new Response(SIN_CONEXION, {
        status: 503, headers: { 'Content-Type': 'text/html; charset=utf-8' }
    })));
});
