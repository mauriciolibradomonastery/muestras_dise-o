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
//   4. Deja los campos de `bloquear` y las celdas editables en solo lectura.
// La página puede saber que está en el visor con window.SOLO_CONSULTA (la usa agenda.html).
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
// pestanas: vistas del informe que se eligen arriba; cada una puede tener su propio `ocultar` y `bloquear`,
//   y `celular`: estilos que solo se aplican en un teléfono (el computador no cambia)
const SOLO_CELULAR = '(pointer: coarse) and (max-width: 640px), (pointer: coarse) and (max-height: 500px)';   // igual que movil.css
const INFORMES = {
    auditorias: {
        carpeta: '../auditorias/', archivo: 'reportes.html', modulo: 'auditorias_nacionales',
        ocultar: '.volver, .btn-borrar',
        pestanas: [
            { nombre: 'Informe', archivo: 'reportes.html' },
            {
                nombre: 'Agenda', archivo: 'agenda.html',
                ocultar: '.barra, #btnNueva, .btn-reaud, .btn-cerrar-def, #modal .hoja-pie, #modal .pista, #fFotoRef, #fPdfPatronaje, '
                    + '#btnEliminarLinea, .btn-mas-color, .caja-siguiente, .caja-final, .btn-mini, #cuerpoLinea .pista',
                bloquear: '#modal input, #modal select, #modal textarea, .chip-color'
            }
        ]
    },
    departamento_tecnico: {
        carpeta: '../PATRONAJE/', archivo: 'reportes_patronaje.html', modulo: 'departamento_tecnico',
        ocultar: 'a[href="patronaje.html"]',
        pestanas: [
            { nombre: 'Informe', archivo: 'reportes_patronaje.html' },
            {
                nombre: 'Tabla', archivo: 'patronaje.html',
                ocultar: '.top-bar, #btnGuardarGlobal, #bulkActions, a[href="reportes_patronaje.html"], '
                    + '[onclick^="abrirBuscadorDiseno"], [onclick^="actualizarDesdeDiseno"], [onclick^="agregarFilaVacia"], '
                    + '#tableBody button, .col-checkbox input',
                bloquear: '#tableBody input, #tableBody select',
                // Cinco columnas fijas no caben en un celular: solo queda fija la referencia
                celular: 'body { padding: 12px; } .header-actions, .acciones-der { flex-wrap: wrap; gap: 8px !important; } '
                    + '.search-input { width: 100%; font-size: 16px; box-sizing: border-box; } '
                    + '.table-container { height: 75vh; max-height: 75vh; } .col-checkbox { display: none; } '
                    + '.col-precinto, .col-pinta, .col-desc { position: relative !important; left: auto !important; box-shadow: none !important; } '
                    + 'th.col-nombre, td.col-nombre { left: 0 !important; right: 0; width: 112px !important; min-width: 112px !important; max-width: 112px !important; white-space: normal !important; box-shadow: 0 0 0 1px #9ca3af; }'
            }
        ]
    },
    comercio_exterior: {
        carpeta: '../COMERCIO_EXTERIOR/', archivo: 'comercio_exterior.html', modulo: 'comercio_exterior',
        ocultar: '#btnSincronizar, #btnSalir',
        paginas: ['comercio_exterior.html', 'desfases.html', 'guia.html']
    }
};

// Se ejecuta DENTRO del informe, antes que su propio código.
function candado(bloquear) {
    window.SOLO_CONSULTA = true;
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

    // Campos y celdas en solo lectura. Se detiene el evento antes de que la página lo vea: así no
    // marca cambios ni intenta autoguardar. Se permite moverse y copiar.
    const campos = '[contenteditable="true"]' + (bloquear ? ', ' + bloquear : '');
    ['beforeinput', 'input', 'change', 'paste', 'cut', 'drop', 'keydown'].forEach(function (tipo) {
        document.addEventListener(tipo, function (e) {
            if (!e.target.closest || !e.target.closest(campos)) return;
            if (tipo === 'keydown' && (e.key === 'Tab' || ((e.ctrlKey || e.metaKey) && /^[ac]$/i.test(e.key)))) return;
            e.preventDefault();
            e.stopImmediatePropagation();
        }, true);
    });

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
    vigilarMarco(supabase);
    pintarPestanas(informe, base);
    await mostrarPagina(informe, base, informe.archivo);
}

function pintarPestanas(informe, base) {
    const barra = document.getElementById('pestanas');
    if (!barra || !informe.pestanas) return;
    informe.pestanas.forEach(p => {
        const boton = document.createElement('button');
        boton.type = 'button';
        boton.textContent = p.nombre;
        boton.dataset.archivo = p.archivo;
        boton.addEventListener('click', () => mostrarPagina(informe, base, p.archivo).catch(alFallar));
        barra.appendChild(boton);
    });
    barra.hidden = false;
}

// Si la página de adentro se va a otra dirección (location.href), esa ya no tiene candado: se retira.
function vigilarMarco(supabase) {
    const marco = document.getElementById('marco');
    marco.addEventListener('load', async () => {
        let direccion = '';
        try { direccion = marco.contentWindow.location.href; } catch (e) { /* otro dominio */ }
        if (direccion === 'about:srcdoc' || direccion === 'about:blank') return;
        console.warn(`${LOG} El informe intentó salir del visor:`, direccion || 'otro dominio');
        marco.srcdoc = '';
        const { data: { session } } = await supabase.auth.getSession();
        if (!session) { location.replace('../index.html'); return; }
        mostrarAviso('Esa página no está en solo consulta', 'Elige otra vista arriba o vuelve al panel.');
    });
}

let ultimaPedida = 0;
async function mostrarPagina(informe, base, archivo) {
    const pedido = ++ultimaPedida;
    const vista = (informe.pestanas || []).find(p => p.archivo === archivo) || {};
    const ocultar = [informe.ocultar, vista.ocultar].filter(Boolean).join(', ');
    const respuesta = await fetch(base + archivo, { cache: 'no-cache' });
    if (!respuesta.ok) throw new Error('El informe respondió ' + respuesta.status);
    const html = await respuesta.text();
    if (pedido !== ultimaPedida) return;         // ya se eligió otra pestaña

    const cabecera = `<base href="${base}"><script>(${candado.toString()})(${JSON.stringify(vista.bloquear || '')});<\/script>`
        + `<style>${ocultar} { display: none !important; }`
        + `[contenteditable] { -webkit-user-modify: read-only !important; }`
        + (vista.bloquear ? `${vista.bloquear} { pointer-events: none !important; }` : '') + '</style>';
    const conCandado = html.replace(/<head[^>]*>/i, etiqueta => etiqueta + cabecera);
    if (conCandado === html) throw new Error('No se pudo poner el candado de solo consulta');   // nunca abrir sin candado

    const marco = document.getElementById('marco');
    marco.srcdoc = vista.celular                // al final, para que gane sobre los estilos de la página
        ? conCandado.replace(/<\/body>(?![\s\S]*<\/body>)/i, `<style media="${SOLO_CELULAR}">${vista.celular}</style>$&`)
        : conCandado;
    marco.hidden = false;
    document.getElementById('aviso').hidden = true;
    document.querySelectorAll('#pestanas button').forEach(b => b.setAttribute('aria-pressed', String(b.dataset.archivo === archivo)));
}

function alFallar(e) {
    console.error(`${LOG} No se pudo abrir el informe.`, e);
    mostrarAviso('No se pudo abrir el informe', 'Revisa tu conexión y vuelve a intentarlo.');
}

abrir().catch(alFallar);
