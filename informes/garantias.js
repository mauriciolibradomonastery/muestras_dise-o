// =====================================================================
// GARANTÍAS · tablero de solo consulta del panel (sql/29)
// ---------------------------------------------------------------------
// Solo LEE garantias_registros, garantias_cargas y presupuesto_comercial.
// Los datos se corrigen en los Excel; una carga diaria los copia aquí.
// Quién puede leerlos lo decide la base (RLS + accesos_panel), no la página.
// Las reglas son las mismas del tablero de Power BI:
//   % devoluciones = unidades de calidad ÷ unidades vendidas, solo en años con ventas
//   límites = p̄ ± 3·σp·σz (p′ de Laney)
// =====================================================================
import { createClient } from 'https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2.119.2/+esm';

const log = crearLogger('garantias');
const supabase = createClient(
    'https://emljzsxypeqecevffmwr.supabase.co',
    'sb_publishable_Y4Cv4QiSPSio1hO4eWvl4A_iTigJS0W',
    { auth: { storage: window.localStorage } }
);
window.sbCliente = supabase;   // sesion.js reutiliza este cliente

const $ = id => document.getElementById(id);
const MESES = ['ene', 'feb', 'mar', 'abr', 'may', 'jun', 'jul', 'ago', 'sep', 'oct', 'nov', 'dic'];
const HORAS_VIEJO = 36;        // carga diaria: más de esto indica que no corrió
const num = n => Math.round(n).toLocaleString('es-CO');
const pct = (n, d = 1) => (n * 100).toLocaleString('es-CO', { minimumFractionDigits: d, maximumFractionDigits: d }) + ' %';
const sumar = filas => filas.reduce((t, r) => t + (r.cantidad || 0), 0);

let registros = [], ventas = [], cargas = [];
const graficos = {};
let seccion = 'resumen';

/** Crea un elemento con texto seguro (los datos nunca se insertan como HTML). */
function el(etiqueta, clase, texto) {
    const e = document.createElement(etiqueta);
    if (clase) e.className = clase;
    if (texto !== undefined) e.textContent = texto;
    return e;
}

function mostrarAviso(titulo, detalle) {
    $('avisoTitulo').textContent = titulo;
    $('avisoDetalle').textContent = detalle;
    $('aviso').hidden = false;
    $('tablero').hidden = true;
}

// ------------------------------------------------------------- carga
async function traerRegistros() {
    const paso = 1000, todo = [];      // Supabase entrega máximo 1000 filas por consulta
    for (;;) {
        const { data, error } = await supabase.from('garantias_registros')
            .select('*').order('id').range(todo.length, todo.length + paso - 1);
        if (error) throw error;
        todo.push(...data);
        if (data.length < paso) return todo;
    }
}

async function iniciar() {
    const { data: { session } } = await supabase.auth.getSession();
    if (!session) { location.replace('../index.html'); return; }

    const { data: autorizado, error } = await supabase.rpc('puede_ver_modulo', { p_modulo: 'garantias' });
    if (error) throw error;
    if (autorizado !== true) {
        mostrarAviso('Acceso restringido', 'Tu correo no está autorizado para ver este informe.');
        return;
    }
    const [filas, v, c] = await Promise.all([
        traerRegistros(),
        supabase.from('presupuesto_comercial').select('anio, mes, vendidas'),
        supabase.from('garantias_cargas').select('filas, archivos, creado_en').order('id', { ascending: false }).limit(1),
    ]);
    if (v.error) throw v.error;
    if (c.error) throw c.error;
    if (!filas.length) {
        mostrarAviso('Aún no hay datos', 'La primera carga de garantías todavía no se ha ejecutado.');
        return;
    }
    registros = filas.map(r => ({ ...r, anio: r.fecha ? Number(r.fecha.slice(0, 4)) : null, mes: r.fecha ? Number(r.fecha.slice(5, 7)) : null }));
    ventas = v.data.map(x => ({ anio: x.anio, mes: x.mes, vendidas: Number(x.vendidas) || 0 }));
    cargas = c.data;
    log.info(`Registros cargados: ${registros.length}`);
    prepararFiltros();
    pintarSello();
    $('aviso').hidden = true;
    $('tablero').hidden = false;
    pintar();
}

function pintarSello() {
    const cuando = cargas[0] && new Date(cargas[0].creado_en);
    const viejo = !cuando || (Date.now() - cuando) / 3600000 > HORAS_VIEJO;
    $('sello').textContent = (cuando
        ? 'Datos al ' + cuando.toLocaleString('es-CO', { timeZone: 'America/Bogota', dateStyle: 'medium', timeStyle: 'short' })
        : 'Sin fecha de carga') + (viejo ? ' · ⚠️ la carga diaria no ha corrido' : '');
    $('sello').classList.toggle('viejo', viejo);
}

// ------------------------------------------------------------ filtros
const FILTROS = { fLinea: 'linea', fProveedor: 'proveedor', fMotivo: 'clasificacion' };

function llenar(id, valores, todos) {
    $(id).replaceChildren(new Option(todos, ''), ...valores.map(v => new Option(v, v)));
}

function prepararFiltros() {
    const unicos = campo => [...new Set(registros.map(r => r[campo]).filter(Boolean))];
    llenar('fAnio', unicos('anio').sort((a, b) => b - a), 'Todos');
    llenar('fLinea', unicos('linea').sort(), 'Todas');
    llenar('fProveedor', unicos('proveedor').sort(), 'Todos');
    llenar('fMotivo', [...new Set(registros.filter(r => r.tipo_registro === 'CALIDAD').map(r => r.clasificacion))].sort(), 'Todos');
    limpiar();
    ['fAnio', 'fPeriodo', ...Object.keys(FILTROS)].forEach(id => $(id).addEventListener('change', pintar));
    $('btnLimpiar').addEventListener('click', () => { limpiar(); pintar(); });
    document.querySelectorAll('.pestanas button').forEach(b =>
        b.addEventListener('click', () => { seccion = b.dataset.seccion; pintar(); }));
}

function limpiar() {
    $('fAnio').selectedIndex = $('fAnio').options.length > 1 ? 1 : 0;   // el año más reciente
    Object.keys(FILTROS).forEach(id => { $(id).value = ''; });
}

const anioElegido = () => Number($('fAnio').value) || null;
const hayFiltroDeProducto = () => Object.keys(FILTROS).some(id => $(id).value);

function filtrar(tipo, ignorar = []) {
    return registros.filter(r => r.tipo_registro === tipo
        && (!anioElegido() || r.anio === anioElegido())
        && Object.entries(FILTROS).every(([id, campo]) => ignorar.includes(id) || !$(id).value || r[campo] === $(id).value));
}

/** Agrupa unidades por campo, de mayor a menor. Los vacíos se cuentan aparte. */
function agrupar(filas, campo) {
    const mapa = new Map();
    let vacias = 0;
    for (const r of filas) {
        if (r[campo] === null || r[campo] === '') vacias += r.cantidad || 0;
        else mapa.set(r[campo], (mapa.get(r[campo]) || 0) + (r.cantidad || 0));
    }
    return { lista: [...mapa].map(([nombre, unidades]) => ({ nombre, unidades })).sort((a, b) => b.unidades - a.unidades), vacias };
}

// ------------------------------------------------- control estadístico
/** Gráfico p′ de Laney del año. Usa todas las garantías: las ventas no están separadas por línea ni proveedor. */
function calcularControl(anio) {
    const meses = ventas.filter(v => v.anio === anio && v.vendidas > 0).sort((a, b) => a.mes - b.mes).map(v => {
        const unidades = sumar(registros.filter(r => r.tipo_registro === 'CALIDAD' && r.anio === anio && r.mes === v.mes));
        return { mes: v.mes, vendidas: v.vendidas, unidades, p: unidades / v.vendidas };
    });
    const vendidas = meses.reduce((t, m) => t + m.vendidas, 0);
    if (!vendidas) return null;
    const media = sumar(registros.filter(r => r.tipo_registro === 'CALIDAD' && r.anio === anio)) / vendidas;
    meses.forEach(m => { m.sigma = Math.sqrt(media * (1 - media) / m.vendidas); m.z = m.sigma ? (m.p - media) / m.sigma : 0; });
    const saltos = meses.slice(1).map((m, i) => Math.abs(m.z - meses[i].z));
    const laney = saltos.length ? saltos.reduce((a, b) => a + b, 0) / saltos.length / 1.128 : null;
    meses.forEach(m => {
        if (laney === null) { m.estado = 'Sin límites'; return; }
        m.superior = media + 3 * m.sigma * laney;
        m.inferior = Math.max(0, media - 3 * m.sigma * laney);
        m.estado = m.p > m.superior ? '▲ Por encima' : m.p < m.inferior ? '▼ Por debajo' : '✓ En control';
    });
    return { media, vendidas, laney, meses, fuera: laney === null ? null : meses.filter(m => !m.estado.startsWith('✓')).length };
}

/** Mes en curso (hora de Colombia): sus cifras todavía van a cambiar. */
const mesEnCurso = (anio, mes) => new Date().toLocaleDateString('sv', { timeZone: 'America/Bogota' }).slice(0, 7) === `${anio}-${String(mes).padStart(2, '0')}`;

// ------------------------------------------------------------- piezas
/** Lista de barras horizontales con su cifra. Si recibe filtroId, cada barra filtra el tablero. */
function barras(id, lista, { total, maximo = 10, filtroId, acumulado = false }) {
    const visibles = lista.slice(0, maximo);
    const mayor = Math.max(1, ...visibles.map(x => x.unidades));
    let suma = 0;
    const nodos = visibles.map(x => {
        suma += x.unidades;
        const item = el(filtroId ? 'button' : 'div', 'item');
        if (filtroId) {
            const activo = $(filtroId).value === x.nombre;
            item.type = 'button';
            item.title = activo ? 'Quitar el filtro' : 'Filtrar por ' + x.nombre;
            item.addEventListener('click', () => { $(filtroId).value = activo ? '' : x.nombre; pintar(); });
        }
        const pista = el('span', 'pista'), barra = el('span', 'barrita'), cifra = el('span', 'cifra', num(x.unidades) + ' ');
        barra.style.width = x.unidades / mayor * 100 + '%';
        pista.append(barra);
        if (total) cifra.append(el('small', '', pct(x.unidades / total) + (acumulado ? ` · acum. ${pct(suma / total, 0)}` : '')));
        item.append(el('span', 'nombre', x.nombre), pista, cifra);
        return item;
    });
    if (lista.length > maximo) nodos.push(el('p', 'vacio', `Y ${num(lista.length - maximo)} más, con ${num(lista.slice(maximo).reduce((t, x) => t + x.unidades, 0))} unidades.`));
    $(id).replaceChildren(...(nodos.length ? nodos : [el('p', 'vacio', 'Sin datos con estos filtros.')]));
}

function tabla(id, encabezados, filas) {
    const cabeza = el('thead'), cuerpo = el('tbody'), fila = (celdas, tipo) => {
        const tr = el('tr'); tr.append(...celdas.map(c => el(tipo, '', c))); return tr;
    };
    cabeza.append(fila(encabezados, 'th'));
    cuerpo.append(...filas.map(f => fila(f, 'td')));
    $(id).replaceChildren(cabeza, cuerpo);
}

function dibujar(id, config) {
    graficos[id]?.destroy();
    graficos[id] = new Chart($(id), config);
}

const EJES = (formato) => ({
    x: { grid: { display: false }, ticks: { color: '#5b6472' } },
    y: { beginAtZero: true, border: { display: false }, grid: { color: '#eceff3' }, ticks: { color: '#5b6472', maxTicksLimit: 6, callback: formato } },
});

function kpi(titulo, valor, detalle) {
    const caja = el('div', 'kpi');
    caja.append(el('div', 'titulo', titulo), el('div', 'valor', valor), el('div', 'detalle', detalle));
    return caja;
}

// ---------------------------------------------------------- secciones
function pintar() {
    document.querySelectorAll('.pestanas button').forEach(b => {
        if (b.dataset.seccion === seccion) b.setAttribute('aria-current', 'true'); else b.removeAttribute('aria-current');
    });
    Object.keys(SECCIONES).forEach(s => { $(s).hidden = s !== seccion; });
    SECCIONES[seccion]();
}

function pintarResumen() {
    const filas = filtrar('CALIDAD'), total = sumar(filas), anio = anioElegido();
    const control = anio && calcularControl(anio);
    const aprobadas = sumar(filas.filter(r => r.estado === 'APROBADO')), rechazadas = sumar(filas.filter(r => r.estado === 'RECHAZADO'));
    const conFiltro = hayFiltroDeProducto();
    const sinTasa = conFiltro ? 'No aplica con filtros: las ventas no están separadas por línea, proveedor ni motivo'
        : !anio ? 'Elige un año' : 'No hay ventas cargadas de ese año';
    const motivo = agrupar(filas, 'clasificacion').lista[0];
    $('kpis').replaceChildren(
        kpi('Unidades en garantía', num(total), `${num(filas.length)} registros de calidad`),
        kpi('% de devoluciones', control && !conFiltro ? pct(control.media, 2) : '—', control && !conFiltro ? `Sobre ${num(control.vendidas)} unidades vendidas` : sinTasa),
        kpi('Aprobadas', total ? pct(aprobadas / total) : '—', `${num(aprobadas)} aprobadas · ${num(rechazadas)} rechazadas`),
        kpi('Motivo principal', motivo ? pct(motivo.unidades / total, 0) : '—', motivo ? `${motivo.nombre} · ${num(motivo.unidades)} unidades` : 'Sin datos'),
        kpi('Meses fuera de control', control && !conFiltro && control.fuera !== null ? String(control.fuera) : '—',
            control && !conFiltro ? `De ${control.meses.length} meses con ventas` : sinTasa),
    );

    const porPeriodo = new Map();
    const semanal = $('fPeriodo').value === 'semana';
    const sumarDias = (iso, d) => { const f = new Date(iso + 'T00:00:00Z'); f.setUTCDate(f.getUTCDate() + d); return f.toISOString().slice(0, 10); };
    const lunes = iso => sumarDias(iso, -((new Date(iso + 'T00:00:00Z').getUTCDay() + 6) % 7));
    const siguiente = clave => semanal ? sumarDias(clave, 7) : clave.endsWith('-12') ? `${Number(clave.slice(0, 4)) + 1}-01` : `${clave.slice(0, 5)}${String(Number(clave.slice(5)) + 1).padStart(2, '0')}`;
    const hoy = new Date().toLocaleDateString('sv', { timeZone: 'America/Bogota' });
    for (const r of filas) {
        if (!r.fecha || r.fecha > hoy) continue;      // las fechas futuras se ven en Control de datos
        const clave = semanal ? lunes(r.fecha) : r.fecha.slice(0, 7);
        porPeriodo.set(clave, (porPeriodo.get(clave) || 0) + (r.cantidad || 0));
    }
    // Rellena con 0 los periodos sin garantías para no esconder huecos
    const claves = [...porPeriodo.keys()].sort(), ultima = claves[claves.length - 1];
    let serie = [];
    for (let c = claves[0]; c && c <= ultima; c = siguiente(c)) serie.push([c, porPeriodo.get(c) || 0]);
    if (semanal) serie = serie.slice(-26);
    dibujar('gUnidades', {
        type: 'bar',
        data: {
            labels: serie.map(([c]) => semanal ? `${Number(c.slice(8))} ${MESES[c.slice(5, 7) - 1]}` : MESES[c.slice(5) - 1] + (anio ? '' : ' ' + c.slice(2, 4)) + (mesEnCurso(c.slice(0, 4), c.slice(5)) ? ' (en curso)' : '')),
            datasets: [{ data: serie.map(([, u]) => u), backgroundColor: '#257de0', borderRadius: 4, maxBarThickness: 38 }],
        },
        options: { maintainAspectRatio: false, animation: false, scales: EJES(num),
            plugins: { legend: { display: false }, tooltip: { displayColors: false, callbacks: {
                title: t => (semanal ? 'Semana del ' : '') + t[0].label, label: t => `${num(t.raw)} unidades` } } } },
    });
    const sinMotivo = filtrar('CALIDAD', ['fMotivo']);
    barras('topMotivos', agrupar(sinMotivo, 'clasificacion').lista, { total: sumar(sinMotivo), maximo: 5, filtroId: 'fMotivo' });
    barras('topReferencias', agrupar(filas, 'referencia').lista, { total, maximo: 5 });
}

function pintarCausas() {
    const filas = filtrar('CALIDAD'), total = sumar(filas);
    const de = (campo, ignorar) => { const f = ignorar ? filtrar('CALIDAD', [ignorar]) : filas; return { ...agrupar(f, campo), total: sumar(f) }; };
    const sinDato = g => g.vacias ? `${pct(g.vacias / g.total, 0)} de las unidades no tiene este dato en el Excel` : 'Todas las unidades tienen este dato';
    const m = de('clasificacion', 'fMotivo'), p = de('proveedor', 'fProveedor'), c = de('coleccion'), l = de('linea', 'fLinea');
    barras('pareto', m.lista, { total: m.total, maximo: 15, filtroId: 'fMotivo', acumulado: true });
    barras('topProveedores', p.lista, { total: p.total, filtroId: 'fProveedor' });
    barras('topColecciones', c.lista, { total: c.total });
    barras('topLineas', l.lista, { total: l.total, filtroId: 'fLinea' });
    barras('estados', agrupar(filas.map(r => ({ estado: r.estado || 'SIN ESTADO', cantidad: r.cantidad })), 'estado').lista, { total });
    $('subProveedores').textContent = sinDato(p);
    $('subColecciones').textContent = sinDato(c);
}

function pintarControl() {
    const anio = anioElegido(), control = anio && calcularControl(anio);
    $('cuerpoControl').hidden = !control;
    if (!control) {
        $('notaControl').textContent = anio ? `No hay ventas cargadas de ${anio}, por eso no se puede calcular el porcentaje.` : 'Elige un año para ver el control estadístico.';
        return;
    }
    $('notaControl').textContent = 'Incluye todas las garantías de calidad: los filtros de línea, proveedor y motivo no se aplican aquí porque las ventas no vienen separadas. '
        + 'Las garantías de un mes pueden venir de ventas de meses anteriores, así que un punto fuera de los límites es una pregunta por investigar, no una conclusión.';
    const { meses, media, laney } = control, fuera = m => laney !== null && !m.estado.startsWith('✓');
    const nombre = m => MESES[m.mes - 1] + (mesEnCurso(anio, m.mes) ? ' (en curso)' : '');
    const linea = (label, data, color, dash) => ({ label, data, borderColor: color, borderDash: dash, borderWidth: 2, pointRadius: 0, pointHoverRadius: 0 });
    dibujar('gControl', {
        type: 'line',
        data: { labels: meses.map(nombre), datasets: [
            { label: '% del mes', data: meses.map(m => m.p), borderColor: '#257de0', borderWidth: 2,
              pointBackgroundColor: meses.map(m => fuera(m) ? '#dc3c3d' : '#257de0'), pointBorderColor: '#fff', pointBorderWidth: 2,
              pointStyle: meses.map(m => fuera(m) ? 'triangle' : 'circle'), pointRadius: meses.map(m => fuera(m) ? 9 : 5), pointHoverRadius: 9 },
            linea('Promedio del año', meses.map(() => media), '#8a93a1'),
            linea('Límite superior', meses.map(m => m.superior), '#4b5563', [6, 5]),
            linea('Límite inferior', meses.map(m => m.inferior), '#4b5563', [2, 4]),
        ] },
        options: { maintainAspectRatio: false, animation: false, interaction: { mode: 'index', intersect: false }, scales: EJES(v => pct(v)),
            plugins: { legend: { position: 'bottom', labels: { color: '#1f2937', boxHeight: 1, boxWidth: 26 } },
                tooltip: { callbacks: { label: t => `${t.dataset.label}: ${pct(t.raw, 2)}` } } } },
    });
    tabla('tControl', ['Mes', 'En garantía', 'Vendidas', '% del mes', 'Límite inferior', 'Límite superior', 'Estado'],
        meses.map(m => [nombre(m), num(m.unidades), num(m.vendidas), pct(m.p, 2), laney === null ? '—' : pct(m.inferior, 2), laney === null ? '—' : pct(m.superior, 2), m.estado]));
    $('pieControl').textContent = `Promedio del año: ${pct(media, 2)}.`
        + (laney === null ? ' Hacen falta al menos dos meses para calcular límites.' : ` Los límites están ajustados a la variación real entre meses (factor de Laney: ${laney.toLocaleString('es-CO', { maximumFractionDigits: 2 })}).`);
}

function pintarCambios() {
    const filas = filtrar('CAMBIO', ['fMotivo']), total = sumar(filas), anio = anioElegido();
    $('subCambios').textContent = `${num(total)} unidades en ${num(filas.length)} registros`;
    const porMes = agrupar(filas.map(r => ({ mes: r.fecha && r.fecha.slice(0, 7), cantidad: r.cantidad })), 'mes').lista
        .sort((a, b) => a.nombre < b.nombre ? -1 : 1).map(x => ({ ...x, nombre: `${MESES[x.nombre.slice(5) - 1]}${anio ? '' : ' ' + x.nombre.slice(0, 4)}` }));
    barras('cambiosMes', porMes, { maximo: 40 });
    barras('cambiosRef', agrupar(filas, 'referencia').lista, { total });
}

function pintarDatos() {
    const anio = anioElegido(), filas = registros.filter(r => !anio || r.anio === anio || !r.fecha);
    const hoy = new Date().toLocaleDateString('sv', { timeZone: 'America/Bogota' });
    const archivos = [...new Set(filas.map(r => r.archivo))].sort();
    const revisiones = {
        'Sin ninguna fecha de calidad': r => !r.fecha,
        'Fecha futura (posible error)': r => r.fecha > hoy,
        'Sin fecha de revisión (se usó la de respuesta)': r => r.origen_fecha.startsWith('RESPUESTA'),
        'Valores ilegibles': r => r.errores,
        'Sin cantidad': r => r.cantidad === null,
        'Sin clasificación de motivo': r => r.clasificacion === 'SIN CLASIFICAR',
        'Sin estado': r => !r.estado,
        'Sin proveedor': r => !r.proveedor,
        'Sin colección': r => !r.coleccion,
        'Sin referencia': r => !r.referencia,
        'Sin línea': r => !r.linea,
    };
    $('subDatos').textContent = `Registros por archivo, de ${num(filas.length)} ${anio ? 'del año ' + anio + ' o sin fecha' : 'en total'}`;
    tabla('tDatos', ['Qué falta', ...archivos, 'Total'], Object.entries(revisiones).map(([texto, falla]) => {
        const malas = filas.filter(falla);
        return [texto, ...archivos.map(a => num(malas.filter(r => r.archivo === a).length)), num(malas.length)];
    }));
    tabla('tCarga', ['Archivo', 'Registros'], (cargas[0]?.archivos || []).map(a => [a.archivo, num(a.filas)]));
}

const SECCIONES = { resumen: pintarResumen, causas: pintarCausas, control: pintarControl, cambios: pintarCambios, datos: pintarDatos };

iniciar().catch(e => {
    log.error('No se pudo abrir el informe', e);
    mostrarAviso('No se pudo abrir el informe', 'Revisa tu conexión y vuelve a intentarlo.');
});
