// v5 (2026-12): ya no se guardan los datos de Supabase.
// Antes se guardaba TODA respuesta GET, incluidas las auditorías y sus fotos: quedaban en el
// celular aun después de cerrar sesión. Al subir la versión, 'activate' borra la caché anterior
// (con esos datos). Sin internet la página abre, pero los datos se piden siempre a la red.
const CACHE = 'auditorias-v5';
// Librerías y fuentes públicas que las páginas necesitan para arrancar con mala señal (no llevan datos).
// Es una lista cerrada: cualquier otro dominio, como Supabase, va directo a la red y sin copia.
const LIBRERIAS = ['cdn.jsdelivr.net', 'cdnjs.cloudflare.com', 'fonts.googleapis.com', 'fonts.gstatic.com'];
const BASICOS = [
    './',
    './index.html',
    './agenda.html',
    './auditoria.html',
    './reportes.html',
    './manifest.json',
    './icono-192.png'
];

self.addEventListener('install', e => {
    e.waitUntil(
        caches.open(CACHE).then(c => c.addAll(BASICOS)).catch(() => {})
    );
    self.skipWaiting();
});

self.addEventListener('activate', e => {
    e.waitUntil(
        caches.keys().then(nombres =>
            Promise.all(nombres.filter(n => n !== CACHE).map(n => caches.delete(n)))
        )
    );
    self.clients.claim();
});

self.addEventListener('fetch', e => {
    if (e.request.method !== 'GET') return;
    const url = new URL(e.request.url);
    if (url.origin !== self.location.origin && !LIBRERIAS.includes(url.hostname)) return;
    e.respondWith(
        fetch(e.request)
            .then(res => {
                const copia = res.clone();
                caches.open(CACHE).then(c => c.put(e.request, copia));
                return res;
            })
            .catch(() => caches.match(e.request))
    );
});