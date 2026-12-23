// =====================================================================
// VISOR DE INFORMES · SOLO CONSULTA
// ---------------------------------------------------------------------
// Muestra un informe existente dentro del panel SIN permitir editar.
// No copia ni modifica la página original: la descarga, le agrega un
// "candado" antes de que corra su código y la muestra en un marco.
//   · Si mañana mejoras el informe original, el visor muestra lo nuevo.
//   · Para editar se sigue entrando por el login de cada módulo.
//
// El candado hace tres cosas:
//   1. Rechaza toda petición que no sea lectura (base, archivos o sincronizador).
//   2. Oculta los botones de borrar y los enlaces a páginas de edición.
//   3. Impide navegar a otra página del sitio, salvo las de `paginas`, que abren aquí mismo.
//
// OJO: el candado protege ESTE visor. Quién puede escribir en la base lo
// deciden las políticas RLS de Supabase, no esta página.
// =====================================================================

const LOG = '[visor]';
const URL_LIBRERIA = 'https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2.119.2/+esm';
const SUPABASE_URL = 'https://emljzsxypeqecevffmwr.supabase.co';
const SUPABASE_KEY = 'sb_publishable_Y4Cv4QiSPSio1hO4eWvl4A_iTigJS0W';

// modulo: si tiene valor, exige que el correo esté autorizado (tabla accesos_panel)
// paginas: otras páginas de consulta de la misma carpeta que se pueden abrir en el visor
const INFORMES = {
    auditorias: {
        carpeta: '../auditorias/', archivo: 'reportes.html', modulo: 'auditorias_nacionales',
        ocultar: '.volver, .btn-borrar'
    },
    departamento_tecnico: {
        carpeta: '../PATRONAJE/', archivo: 'reportes_patronaje.html', modulo: 'departamento_tecnico',
        ocultar: 'a[href="patronaje.html"]'
    },
    comercio_exterior: {
        carpeta: '../COMERCIO_EXTERIOR/', archivo: 'comercio_exterior.html', modulo: 'comercio_exterior',
        ocultar: '#btnSincronizar, #btnSalir',
        paginas: ['comercio_exterior.html', 'desfases.html', 'guia.html']
    }
};

// Se ejecuta DENTRO del informe, antes que su propio código.
function candado() {
    const original = window.fetch.bind(window);
    window.fetch = function (recurso, opciones) {
        const esPeticion = recurso instanceof Request;
        const url = new URL(esPeticion ? recurso.url : String(recurso), document.baseURI);
        const metodo = String((opciones && opciones.method) || (esPeticion ? recurso.method : 'GET')).toUpperCase();
        const esSesion = url.pathname.startsWith('/auth/v1/');      // renovar la sesión no modifica datos
        if (!esSesion && metodo !== 'GET' && metodo !== 'HEAD') {
            console.warn('[visor] Escritura bloqueada:', metodo, url.pathname);
            return Promise.resolve(new Response(
                JSON.stringify({ message: 'Vista de solo consulta: aquí no se puede modificar información.', code: 'SOLO_LECTURA' }),
                { status: 403, headers: { 'Content-Type': 'application/json' } }));
        }
        return original(recurso, opciones);
    };

    document.addEventListener('click', function (e) {
        const a = e.target.closest && e.target.closest('a[href]');
        if (!a) return;
        const texto = a.getAttribute('href');
        if (texto.startsWith('#')) {
            e.preventDefault();
            const destino = texto.length > 1 && document.getElementById(texto.slice(1));
            if (destino) destino.scrollIntoView();
            return;
        }
        const url = new URL(a.href, document.baseURI);
        if (/^https?:$/.test(url.protocol) && url.origin === window.parent.location.origin) {
            e.preventDefault();
            window.parent.abrirEnVisor(url.href);                   // solo abre las páginas permitidas
        }
    }, true);

    // La actividad dentro del marco cuenta para el cierre por inactividad del panel
    ['click', 'keydown', 'scroll', 'touchstart'].forEach(function (tipo) {
        document.addEventListener(tipo, function () {
            window.parent.document.dispatchEvent(new Event(tipo));
        }, { passive: true, capture: true });
    });
}

function mostrarAviso(titulo, detalle) {
    document.getElementById('marco').hidden = true;
    document.getElementById('avisoTitulo').textContent = titulo;
    document.getElementById('avisoDetalle').textContent = detalle;
    document.getElementById('aviso').hidden = false;
}

async function abrir() {
    const informe = INFORMES[document.body.dataset.informe];
    if (!informe) throw new Error('Informe desconocido: ' + document.body.dataset.informe);

    const { createClient } = await import(URL_LIBRERIA);
    const supabase = createClient(SUPABASE_URL, SUPABASE_KEY, { auth: { storage: window.localStorage } });
    window.sbCliente = supabase;                 // sesion.js reutiliza este cliente

    const { data: { session } } = await supabase.auth.getSession();
    if (!session) { location.replace('../index.html'); return; }

    if (informe.modulo) {
        const { data, error } = await supabase.rpc('puede_ver_modulo', { p_modulo: informe.modulo });
        if (error) {                             // ante la duda, no se muestra
            console.error(`${LOG} No se pudo comprobar el permiso.`, error);
            mostrarAviso('No se pudo comprobar tu acceso', 'Intenta de nuevo en unos minutos. Si continúa, avisa a Mauricio.');
            return;
        }
        if (data !== true) {
            mostrarAviso('Acceso restringido', 'Tu correo no está autorizado para ver este informe.');
            return;
        }
    }

    const base = new URL(informe.carpeta, location.href).href;
    window.abrirEnVisor = href => {
        const pagina = (informe.paginas || []).find(p => base + p === href.split(/[?#]/)[0]);
        if (pagina) mostrarPagina(informe, base, pagina).catch(alFallar);
    };
    await mostrarPagina(informe, base, informe.archivo);
}

async function mostrarPagina(informe, base, archivo) {
    const respuesta = await fetch(base + archivo, { cache: 'no-cache' });
    if (!respuesta.ok) throw new Error('El informe respondió ' + respuesta.status);
    const html = await respuesta.text();

    const cabecera = `<base href="${base}"><script>(${candado.toString()})();<\/script>`
        + `<style>${informe.ocultar} { display: none !important; }</style>`;
    const conCandado = html.replace(/<head[^>]*>/i, etiqueta => etiqueta + cabecera);
    if (conCandado === html) throw new Error('No se pudo poner el candado de solo consulta');   // nunca abrir sin candado

    const marco = document.getElementById('marco');
    marco.srcdoc = conCandado;
    marco.hidden = false;
}

function alFallar(e) {
    console.error(`${LOG} No se pudo abrir el informe.`, e);
    mostrarAviso('No se pudo abrir el informe', 'Revisa tu conexión y vuelve a intentarlo.');
}

abrir().catch(alFallar);
