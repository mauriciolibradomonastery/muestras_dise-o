// =====================================================================
// WIPS DE DISEÑO EN CELULAR · tarjetas, filtros y cambio a tabla
// ---------------------------------------------------------------------
// Solo actúa en pantallas táctiles pequeñas (la misma condición de
// movil.css). No agrega ni quita celdas: el guardado de la página lee
// las celdas por posición y no debe notar ninguna diferencia.
// =====================================================================
const CELULAR = matchMedia(document.getElementById('estiloMovil').media);
const PREFERENCIA = 'wips_movil_vista';

// Resumen de la tarjeta cerrada: columna -> estilo. Se busca por nombre, no por posición.
const RESUMEN = {
    'IMAGEN': 'grid-column: 1; grid-row: 1 / 4;',
    'REFERENCIA': 'grid-column: 2 / -1; grid-row: 1; font-size: 17px !important; padding-right: 34px !important;',
    'COLECCIÓN': 'grid-column: 2; grid-row: 2;',
    'COLOR COLECCIÓN': 'grid-column: 3; grid-row: 2;',
    'LINEA': 'grid-column: 2; grid-row: 3;',
    'ESTADO': 'grid-column: 3; grid-row: 3;'
};
const SIN_ETIQUETA = ['IMAGEN', 'REFERENCIA'];

const encabezado = document.getElementById('tableHeaderRow');
const cuerpo = document.getElementById('tableBody');

// El título trae también "#número" y la flecha de ordenar; el nombre es el único texto suelto.
function nombreColumna(th) {
    const texto = [...th.childNodes].find(n => n.nodeType === Node.TEXT_NODE && n.textContent.trim());
    return texto ? texto.textContent.trim() : '';
}

function crearEstilos() {
    const nombres = [...encabezado.children].map(nombreColumna);
    const celda = i => `.tarjetas #tablaWips tbody tr > td:nth-child(${i + 1})`;
    const reglas = [`${celda(0)} { position: absolute !important; top: 10px; right: 12px; left: auto; padding: 0; z-index: 1; }`];
    const visibles = [':nth-child(1)'];
    const cerrada = i => `.tarjetas #tablaWips tbody tr:not(.abierta) > td:nth-child(${i + 1})`;

    nombres.forEach((nombre, i) => {
        if (!nombre) return;
        const etiqueta = JSON.stringify(nombre.charAt(0) + nombre.slice(1).toLowerCase());
        if (!SIN_ETIQUETA.includes(nombre.toUpperCase())) reglas.push(`${celda(i)}::before { content: ${etiqueta}; }`);
        reglas.push(`.tarjetas #tableFilterRow th:nth-child(${i + 1})::before { content: ${etiqueta}; }`);
        const estilo = RESUMEN[nombre.toUpperCase()];
        if (estilo) { reglas.push(`${cerrada(i)} { ${estilo} }`); visibles.push(`:nth-child(${i + 1})`); }
        // Los textos largos ocupan todo el ancho
        else if (/OB(S)?ERVACION/i.test(nombre)) reglas.push(`${celda(i)} { grid-column: 1 / -1; }`);
    });
    const abierta = nombre => celda(nombres.findIndex(n => n.toUpperCase() === nombre));
    reglas.push(`${abierta('IMAGEN')} { grid-column: 1; grid-row: 1; }`);
    reglas.push(`${abierta('REFERENCIA')} { grid-column: 2; grid-row: 1; font-size: 17px !important; padding-right: 34px !important; }`);
    reglas.push(`.tarjetas #tablaWips tbody tr:not(.abierta) > td:not(${visibles.join(', ')}) { display: none; }`);

    const estilo = document.createElement('style');
    estilo.textContent = `@media ${CELULAR.media} {\n${reglas.join('\n')}\n}`;
    document.head.appendChild(estilo);
}

function crearBarra() {
    const barra = document.createElement('div');
    barra.className = 'movil-barra';
    barra.innerHTML = `<button type="button" id="movilFiltros">🔎 Filtros</button>
                       <button type="button" id="movilVista"></button>`;
    document.querySelector('.table-container').before(barra);

    const clases = document.body.classList;
    const pintar = () => {
        const tarjetas = CELULAR.matches && localStorage.getItem(PREFERENCIA) !== 'tabla';
        clases.toggle('tarjetas', tarjetas);
        barra.hidden = !CELULAR.matches;
        barra.style.display = CELULAR.matches ? '' : 'none';
        document.getElementById('movilVista').textContent = tarjetas ? '▦ Ver como tabla' : '▤ Ver como tarjetas';
        document.getElementById('movilFiltros').style.display = tarjetas ? '' : 'none';
    };
    document.getElementById('movilVista').onclick = () => {
        localStorage.setItem(PREFERENCIA, clases.contains('tarjetas') ? 'tabla' : 'tarjetas');
        pintar();
    };
    document.getElementById('movilFiltros').onclick = e => {
        const abierto = clases.toggle('con-panel-filtros');
        e.currentTarget.setAttribute('aria-pressed', abierto);
        if (abierto) document.querySelector('.table-container').scrollTop = 0;
    };
    CELULAR.addEventListener('change', pintar);
    pintar();
}

function iniciar() {
    crearEstilos();
    crearBarra();
    // Sin esto, el toque que abre la tarjeta deja el cursor en una celda y sale el teclado
    cuerpo.addEventListener('mousedown', e => {
        if (document.body.classList.contains('tarjetas') && e.target.parentElement === cuerpo) e.preventDefault();
    });
    // Las celdas de una tarjeta cerrada no reciben el toque, así que llega a la fila
    cuerpo.addEventListener('click', e => {
        if (!document.body.classList.contains('tarjetas') || e.target.parentElement !== cuerpo) return;
        const abierta = e.target.classList.toggle('abierta');
        if (!abierta) e.target.scrollIntoView({ block: 'nearest' });
    });
}

if (encabezado.children.length) iniciar();
else new MutationObserver((_, vigia) => { vigia.disconnect(); iniciar(); }).observe(encabezado, { childList: true });
