// =====================================================================
// SERVICE WORKER · Monastery Informes (app instalable)
// ---------------------------------------------------------------------
// Qué hace y por qué:
//   1. Guarda en el teléfono SOLO archivos propios del sitio (HTML, JS,
//      íconos, logo). Así la app abre rápido y muestra un aviso claro
//      si no hay internet.
//   2. NUNCA guarda respuestas de Supabase ni de otros dominios (CDN,
//      Google Fonts, Power BI, Canva). Los datos de negocio (costos,
//      producción, auditorías) no deben quedar copiados en un celular
//      que se puede perder; además siempre deben verse frescos.
//   3. Las páginas (HTML) se piden primero a la red: si publicas un
//      cambio en GitHub, el usuario lo ve en la siguiente apertura.
//      Solo si no hay red se usa la última copia guardada.
//
// Al cambiar este archivo, sube VERSION: el navegador detecta el cambio,
// instala la nueva versión y borra las copias viejas.
// Alcance: toda la carpeta del sitio, EXCEPTO /auditorias/, que tiene su
// propio service worker (un alcance más específico tiene prioridad).
// =====================================================================

const VERSION = 'monastery-informes-v1';
const LOG = '[sw]';

// Archivos livianos que conviene tener desde la instalación
const BASICOS = [
    './menu.html',
    './index.html',
    './offline.html',
    './sesion.js',
    './logo.png',
    './favicon.png',
    './manifest.webmanifest',
    './iconos/icono-192.png',
    './iconos/icono-512.png'
];

self.addEventListener('install', (evento) => {
    evento.waitUntil(
        caches.open(VERSION)
            .then((cache) => cache.addAll(BASICOS))
            // Si falla la precarga la app sigue funcionando en línea; solo se registra.
            .catch((e) => console.warn(`${LOG} No se pudo precargar el inicio:`, e))
    );
    self.skipWaiting();
});

self.addEventListener('activate', (evento) => {
    evento.waitUntil(
        caches.keys()
            .then((nombres) => Promise.all(
                nombres.filter((n) => n.startsWith('monastery-informes-') && n !== VERSION)
                       .map((n) => caches.delete(n))))
            .then(() => self.clients.claim())
    );
});

self.addEventListener('fetch', (evento) => {
    const peticion = evento.request;
    if (peticion.method !== 'GET') return;                 // POST/PATCH (guardados) van directo a la red

    const url = new URL(peticion.url);
    if (url.origin !== self.location.origin) return;       // Supabase, CDN, Power BI, Canva: el navegador decide, no se guarda nada

    if (peticion.mode === 'navigate') {
        // Páginas: red primero, copia guardada si no hay internet
        evento.respondWith(redPrimero(peticion, true));
        return;
    }
    // Scripts, imágenes e íconos propios: red primero también (son pocos y pequeños),
    // así nunca queda pegada una versión vieja de sesion.js o utilidades.js.
    evento.respondWith(redPrimero(peticion, false));
});

async function redPrimero(peticion, esPagina) {
    try {
        const respuesta = await fetch(peticion);
        if (respuesta.ok && respuesta.type === 'basic') {
            const copia = respuesta.clone();
            caches.open(VERSION)
                .then((cache) => cache.put(peticion, copia))
                .catch((e) => console.warn(`${LOG} No se guardó copia de ${peticion.url}:`, e));
        }
        return respuesta;
    } catch (errorRed) {
        const guardada = await caches.match(peticion, { ignoreSearch: esPagina });
        if (guardada) return guardada;
        if (esPagina) {
            const aviso = await caches.match('./offline.html');
            if (aviso) return aviso;
        }
        console.warn(`${LOG} Sin red y sin copia para ${peticion.url}`);
        return Response.error();
    }
}
