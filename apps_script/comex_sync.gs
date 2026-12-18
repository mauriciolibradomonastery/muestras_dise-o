/**
 * =====================================================================
 * SINCRONIZADOR COMERCIO EXTERIOR  ·  Monastery
 * ---------------------------------------------------------------------
 * Lee el "Informe de Importaciones & Exportaciones" (Google Drive) y lo
 * copia a Supabase (tabla comex_embarques) para la página
 * COMERCIO_EXTERIOR/comercio_exterior.html. SOLO LEE el informe: nunca lo modifica.
 *
 * INSTALACIÓN (una sola vez, ~10 minutos)
 *   1. En Supabase → SQL Editor ejecuta:   select public.comex_nuevo_token();
 *      Copia el texto que devuelve (es la "llave" del sincronizador; no
 *      lo pegues en chats, correos ni en GitHub).
 *   2. Entra a https://script.google.com con la cuenta que puede VER el
 *      informe → Nuevo proyecto → pega este archivo completo.
 *   3. Configuración del proyecto (ícono ⚙️) → Propiedades del script →
 *      agrega:  TOKEN_SYNC = <el texto del paso 1>
 *   4. Selecciona la función "sincronizarComex" → Ejecutar. Acepta los
 *      permisos (leer hojas de cálculo y conectarse a un servicio externo).
 *      En "Registro de ejecución" debe decir: activas=N, finalizadas=M.
 *   5. Selecciona "instalarActivador" → Ejecutar. Desde ahí se sincroniza
 *      sola cada 5 minutos (MINUTOS_ENTRE_SINCRONIZACIONES).
 *   6. (Botón "Sincronizar ahora" de la página) Implementar → Nueva
 *      implementación → tipo "Aplicación web" → Ejecutar como: "Yo" →
 *      Quién tiene acceso: "Cualquier usuario" → Implementar. Copia la URL
 *      que termina en /exec y pásasela a quien mantiene la página
 *      (va en URL_SINCRONIZAR de COMERCIO_EXTERIOR/comercio_exterior.html).
 *      ¿"Cualquier usuario" es seguro? Sí: doPost solo sincroniza si recibe
 *      una sesión válida de Supabase (alguien que inició sesión en la página),
 *      y máximo una vez por minuto. No devuelve datos, solo cuántas filas cargó.
 *
 * SI ALGO FALLA
 *   · "Token de sincronización inválido": repite los pasos 1 y 3.
 *   · "No se encontró la pestaña": alguien cambió el nombre de la pestaña;
 *     ajusta PESTANAS_ACTIVAS / PESTANA_FINALIZADAS abajo.
 *   · Si una pestaña llega vacía, Supabase NO borra los datos anteriores.
 *   · Las ejecuciones fallidas se ven en Apps Script → Ejecuciones, y Google
 *     te avisa por correo.
 * =====================================================================
 */

const CONFIG = {
  ID_INFORME: '1klwziYdwd7z5q1UjPBwFTFnPxZdUwRPbt37vImNBDZU',
  SUPABASE_URL: 'https://emljzsxypeqecevffmwr.supabase.co',
  // Llave pública (la misma de las páginas web). No da acceso a datos: la
  // función comex_cargar exige además el TOKEN_SYNC secreto.
  SUPABASE_KEY: 'sb_publishable_Y4Cv4QiSPSio1hO4eWvl4A_iTigJS0W',
  // Activas: TODAS las pestañas en curso se envían juntas (una sola carga atómica).
  //   Importaciones y CI Blu = llegan a Colombia (CI Blu: se paga al proveedor por un tercero).
  //   Exportaciones = viajan del origen a Estados Unidos, México o Aruba.
  PESTANAS_ACTIVAS: ['Importaciones', 'CI Blu', 'Exportaciones EE.UU.', 'Exportaciones Mexico', 'Exportaciones Aruba'],
  // Finalizadas: el consolidado de las 5 pestañas anteriores.
  PESTANA_FINALIZADAS: 'Consolidado finalizado',
  COLUMNA_CLAVE_MIN: 3,   // una fila necesita al menos 3 celdas con datos para contar
  // Cada cuánto se sincroniza sola. Apps Script solo acepta 1, 5, 10, 15 o 30.
  // 5 min ≈ 288 ejecuciones/día de ~10 s: muy por debajo de la cuota diaria de activadores.
  MINUTOS_ENTRE_SINCRONIZACIONES: 5,
  // Tiempo mínimo entre dos clics de "Sincronizar ahora" (protege la cuota y el informe).
  SEGUNDOS_ENTRE_MANUALES: 60,
};

/** Punto de entrada: sincroniza todas las pestañas configuradas. */
function sincronizarComex() {
  const token = PropertiesService.getScriptProperties().getProperty('TOKEN_SYNC');
  if (!token) throw new Error('Falta la propiedad TOKEN_SYNC (ver instrucciones arriba del archivo).');

  // Evita dos sincronizaciones a la vez (por ejemplo, manual + automática)
  const candado = LockService.getScriptLock();
  if (!candado.tryLock(30000)) {
    console.warn('[comex] Ya hay una sincronización en curso; se omite esta.');
    return null;
  }
  try {
    const libro = SpreadsheetApp.openById(CONFIG.ID_INFORME);
    const pestana = nombre => {
      const hoja = libro.getSheetByName(nombre);
      if (!hoja) throw new Error(`No se encontró la pestaña "${nombre}" en el informe.`);
      return hoja;
    };
    // Se leen TODAS antes de enviar: si una pestaña falta, no se toca nada en Supabase.
    const activas = CONFIG.PESTANAS_ACTIVAS.flatMap(nombre =>
      leerPestana(pestana(nombre)).map(f => ({ ...f, _hoja: nombre })));
    const finalizadas = leerPestana(pestana(CONFIG.PESTANA_FINALIZADAS));

    // Sin filas activas no se envía (Supabase rechazaría el arreglo vacío para no borrar por error)
    const nAct = activas.length ? enviar(token, 'activa', activas) : 0;
    if (!activas.length) console.warn('[comex] Ninguna pestaña activa trae filas: se conservan las activas anteriores.');
    const nFin = enviar(token, 'finalizada', finalizadas);
    console.info(`[comex] Sincronización correcta: activas=${nAct}, finalizadas=${nFin}`);
    return { activas: nAct, finalizadas: nFin };
  } finally {
    candado.releaseLock();
  }
}

/**
 * Convierte una pestaña en objetos { encabezado_normalizado: texto }.
 * Se usan los valores TAL COMO SE VEN (getDisplayValues): así "25-sep-26"
 * llega igual que en pantalla y Supabase lo interpreta con comex_fecha().
 * @param {GoogleAppsScript.Spreadsheet.Sheet} hoja
 * @returns {Object[]}
 */
function leerPestana(hoja) {
  const valores = hoja.getDataRange().getDisplayValues();
  if (valores.length < 2) return [];
  const llaves = llavesDeEncabezado(valores[0]);
  const filas = [];
  for (let i = 1; i < valores.length; i++) {
    const fila = valores[i];
    const llenas = fila.filter(v => String(v).trim() !== '').length;
    if (llenas < CONFIG.COLUMNA_CLAVE_MIN) continue;   // filas vacías o de totales sueltos
    const obj = { _fila: i + 1 };
    llaves.forEach((k, j) => {
      const v = String(fila[j] ?? '').trim();
      if (k && v !== '') obj[k] = v;
    });
    filas.push(obj);
  }
  return filas;
}

/**
 * Normaliza encabezados: minúsculas, sin tildes ni espacios dobles.
 * Si un encabezado se repite (ej. "Origen " y "Origen"), el segundo queda "origen #2".
 * @param {string[]} encabezados
 */
function llavesDeEncabezado(encabezados) {
  const vistos = {};
  return encabezados.map(h => {
    const k = String(h).normalize('NFD').replace(/[\u0300-\u036f]/g, '')
      .replace(/\s+/g, ' ').trim().toLowerCase();
    if (!k) return '';
    vistos[k] = (vistos[k] || 0) + 1;
    return vistos[k] === 1 ? k : `${k} #${vistos[k]}`;
  });
}

/** Envía las filas a Supabase. Reintenta 3 veces ante fallas de red o del servidor. */
function enviar(token, estado, filas) {
  const url = `${CONFIG.SUPABASE_URL}/rest/v1/rpc/comex_cargar`;
  const opciones = {
    method: 'post',
    contentType: 'application/json',
    headers: { apikey: CONFIG.SUPABASE_KEY, Authorization: `Bearer ${CONFIG.SUPABASE_KEY}` },
    payload: JSON.stringify({ p_token: token, p_estado: estado, p_filas: filas }),
    muteHttpExceptions: true,
  };
  let ultimoError = '';
  for (let intento = 1; intento <= 3; intento++) {
    const r = UrlFetchApp.fetch(url, opciones);
    const codigo = r.getResponseCode();
    const cuerpo = r.getContentText();
    if (codigo >= 200 && codigo < 300) return Number(cuerpo);
    ultimoError = `HTTP ${codigo}: ${cuerpo.slice(0, 300)}`;
    // 4xx = error nuestro (token, datos): reintentar no sirve
    if (codigo >= 400 && codigo < 500) break;
    console.warn(`[comex] Intento ${intento} falló (${ultimoError}); reintentando…`);
    Utilities.sleep(2000 * intento);
  }
  throw new Error(`[comex] No se pudo cargar "${estado}" en Supabase. ${ultimoError}`);
}

/** Crea (o reemplaza) el activador automático. Ejecutarlo de nuevo no duplica activadores. */
function instalarActivador() {
  ScriptApp.getProjectTriggers()
    .filter(t => t.getHandlerFunction() === 'sincronizarComex')
    .forEach(t => ScriptApp.deleteTrigger(t));
  ScriptApp.newTrigger('sincronizarComex').timeBased()
    .everyMinutes(CONFIG.MINUTOS_ENTRE_SINCRONIZACIONES).create();
  console.info(`[comex] Activador instalado: cada ${CONFIG.MINUTOS_ENTRE_SINCRONIZACIONES} minutos.`);
}

/** Compatibilidad con la instrucción anterior: ahora instala el activador de 5 minutos. */
function instalarActivadorHorario() { instalarActivador(); }

// ---------------------------------------------------------------------
// BOTÓN "SINCRONIZAR AHORA" (aplicación web)
// ---------------------------------------------------------------------
/**
 * La página envía { access_token } como text/plain (así el navegador no hace la consulta
 * previa CORS, que Apps Script no sabe responder).
 * @param {GoogleAppsScript.Events.DoPost} e
 */
function doPost(e) {
  try {
    const cuerpo = JSON.parse((e && e.postData && e.postData.contents) || '{}');
    const usuario = usuarioDeSupabase(cuerpo.access_token);
    if (!usuario) return respuesta({ ok: false, motivo: 'sesion_invalida' });

    // Freno: máximo una sincronización manual por minuto, para todos los usuarios
    const cache = CacheService.getScriptCache();
    if (cache.get('ultima_manual')) return respuesta({ ok: false, motivo: 'muy_seguido', esperar: CONFIG.SEGUNDOS_ENTRE_MANUALES });
    cache.put('ultima_manual', '1', CONFIG.SEGUNDOS_ENTRE_MANUALES);

    console.info(`[comex] Sincronización manual pedida por ${usuario}`);
    const r = sincronizarComex();
    if (!r) return respuesta({ ok: false, motivo: 'en_curso' });
    return respuesta({ ok: true, activas: r.activas, finalizadas: r.finalizadas });
  } catch (err) {
    console.error('[comex] Falló la sincronización manual', err);
    // No se devuelve el detalle técnico al navegador: queda en Apps Script → Ejecuciones
    return respuesta({ ok: false, motivo: 'error' });
  }
}

/**
 * Valida el token de sesión con Supabase Auth. Devuelve el correo si es válido; si no, null.
 * @param {string} token
 * @returns {string|null}
 */
function usuarioDeSupabase(token) {
  if (!token || typeof token !== 'string' || token.length > 4000) return null;
  const r = UrlFetchApp.fetch(`${CONFIG.SUPABASE_URL}/auth/v1/user`, {
    method: 'get',
    headers: { apikey: CONFIG.SUPABASE_KEY, Authorization: `Bearer ${token}` },
    muteHttpExceptions: true,
  });
  if (r.getResponseCode() !== 200) {
    console.warn(`[comex] Sesión rechazada por Supabase (HTTP ${r.getResponseCode()})`);
    return null;
  }
  return JSON.parse(r.getContentText()).email || 'usuario sin correo';
}

/** @param {Object} obj */
function respuesta(obj) {
  return ContentService.createTextOutput(JSON.stringify(obj)).setMimeType(ContentService.MimeType.JSON);
}
