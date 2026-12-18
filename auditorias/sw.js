// v5 (2026-12): ya no se guardan respuestas de Supabase ni de otros dominios.
// Antes se guardaba TODO lo que pasaba por aquí, incluidos los datos de las
// auditorías que devuelve Supabase; quedaban en el celular aun después de cerrar
// sesión. Al subir la versión, 'activate' borra la caché vieja (con esos datos).
const CACHE = 'auditorias-v5';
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
    // Solo archivos propios del sitio. Supabase, fuentes y CDN van directo a la red, sin copia.
    if (new URL(e.request.url).origin !== self.location.origin) return;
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