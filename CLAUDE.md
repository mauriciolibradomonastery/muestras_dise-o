# CLAUDE.md — Sistema de muestras y patronaje (Monastery · Departamento Técnico)

Contexto para Claude Code. Léelo completo antes de tocar código. Responde y comenta en **español**.
Última actualización: 2026-11-25.

## 1. Qué es este proyecto

Sitio web estático (HTML + JavaScript sin framework ni build) para el Departamento Técnico de Monastery
(retail de ropa premium, Colombia). Registra muestras de diseño, hace el seguimiento de patronaje/auditoría
de cada muestra y genera reportes de gestión.

- **Hosting:** GitHub Pages, publica la rama `main` del repo `mauriciolibradomonastery/muestras_dise-o`.
  Cada commit a `main` sale a producción en 1–2 minutos. No hay entorno de pruebas separado.
- **Base de datos:** Supabase (Postgres + Auth + Storage). Proyecto `emljzsxypeqecevffmwr`
  (`monastery_diseño_muestras`, organización de Monastery — no confundir con la cuenta de Alfillabs).
- **Usuarios:** varias personas editan la misma tabla al mismo tiempo. Zona horaria America/Bogota (UTC-5).
- **Dueño:** Mauricio Librado (analista de datos, no desarrollador de tiempo completo). Explica el *porqué*
  de cada cambio con nivel técnico moderado.

## 2. Estructura del repositorio

```
/                       Páginas del módulo de muestras (Diseño)
  index.html            Login general
  menu.html             Menú. El inventario (formulario, dashboard, reportes) se abre desde Diseño → "Inventario de Muestras" (submenú `#submenuInventario`)
  formulario.html       Registro de muestras → tabla `prendas`
  dashboard.html, reportes.html, salidas.html, produccion.html, seguimiento_diseno.html
  preorden.html         Pre-orden de compra (hoja OC del Excel) desde simulaciones guardadas → tabla `preordenes`. La "foto" es el resumen del simulador; las imágenes de la simulación también salen si existen; si no tiene, se añaden a mano en la pre-orden (`fotos_manuales`, sql/24). Impreso en carta (`.i-hoja`)
  sesion.js             Guardián de sesión (compartido)
  utilidades.js         Logger (crearLogger), crearRecargaAgrupada (agrupa recargas tras editar/importar)
                        y subirFotoInventario (comprime y sube la foto a Storage).
                        Lo usan dashboard, salidas y formulario.
  comercio_exterior.html  Solo redirige a /COMERCIO_EXTERIOR/ (enlace viejo, 2026-12-18)
  logo.png, fondo.png, favicon.png
/apps_script/           comex_sync.gs: sincronizador Drive → Supabase (se instala en script.google.com, no en GitHub Pages)
                        Activador cada 5 min + doPost (botón "Sincronizar ahora", valida la sesión de Supabase, 1/min).
/COMERCIO_EXTERIOR/     Módulo del área de Comercio Exterior (otro departamento: login propio, NO aparece en menu.html). Documentación técnica: COMERCIO_EXTERIOR/README.md
  index_comex.html      Login de comercio exterior
  desfases.html         Cuadro de desfases (fechas del informe + días entre pasos consecutivos, promedio/mediana arriba).
                        Lee `crudo`; columnas dinámicas según los datos visibles (el consolidado trae menos fechas).
  guia.html             Guía de lectura del tablero (botón junto a "Cómo se calcula"). Sin capturas ni nombres reales: el repo es público; la versión con capturas es un PDF fuera del repo.
  comercio_exterior.html  Lead time (activas / finalizadas / calidad de datos) → tabla `comex_embarques`.
                        Usa ../sesion.js con data-login="index_comex.html" y ../utilidades.js.
                        Estado = consecutivo de fechas + "Última novedad" (última anotación "Mes. día:" de Observaciones).
                        URL_SINCRONIZAR = URL /exec del Apps Script (botón "Sincronizar ahora"); activador cada 5 min.
                        ⚠️ El login separado NO es control de acceso: la sesión de Supabase es la misma
                        para todo el sitio. La separación real por área debe hacerse con RLS.
/PATRONAJE/             Módulo del Departamento Técnico
  index_patronaje.html  Login de patronaje
  patronaje.html        Tabla de trabajo (la página crítica) → tabla `dpto_tecnico`
  reportes_patronaje.html  Reportes/KPIs (solo lectura)
  sesion.js             Copia del guardián de sesión (mantener igual a la de la raíz)
/auditorias/            Módulo de auditorías (agenda, auditoria, medidas). Revisado solo por logs (§10).
/sql/                   Scripts SQL aplicados (desde el 08). Los anteriores no están en el repo.
/public/                Solo redirecciones (index, menu, formulario, dashboard, reportes, salidas → ../X.html).
                        Antes: versión VIEJA conectada a Firebase (retirada 2026-11-25, paso 2.2).
                        ⚠️ No confundir con la carpeta "public" del escritorio del usuario = raíz del repo.
```

Nota: `PATRONAJE/fondo.png` no existe (404 inofensivo; el fondo está en la raíz).

## 3. Supabase: tablas y objetos

RLS está **activo** en todas las tablas. Solo el rol `authenticated` tiene acceso. La llave
`sb_publishable_...` en el código es pública por diseño; **nunca** pongas una service_role key en el repo.

| Objeto | Uso | Acceso web |
|---|---|---|
| `public.prendas` | Inventario de muestras (formulario.html). Columnas sueltas: `precinto`, `referencia`, `genero`, `proveedor`, `coleccion`, `cantidad`, `fotoUrl` (enlace a Storage `inventario-fotos`; desde 2026-11-25 ya no hay base64), `fechaServidor` (fecha de registro; **no existe `created_at`**), etc. | lectura/escritura |
| `public.dpto_tecnico` | Tabla de trabajo de patronaje. `id uuid`, `precinto text`, `datos jsonb` (arreglo de 30 posiciones), `created_at`. | lectura/escritura |
| `public.dpto_tecnico_cambios` | **Historial automático** (trigger `trg_dpto_tecnico_historial`): por cada campo cambiado guarda valor anterior, nuevo, usuario y hora; en DELETE guarda la fila completa. No registra columnas calculadas (14, 18, 26, 27, 28). Activo desde 2026-11-24. | **solo SELECT** |
| `public.dpto_tecnico_historico` | Histórico importado del Excel (ene–jul 2026, 1.070 filas, lote `excel_dpto_tecnico_2026_01_a_07`). Columnas de texto con nombres propios (`fecha_ingreso`, `proveedor`, `fecha_final`…). Solo la usa el reporte. | **solo SELECT** |
| `public.festivos` | `fecha date` PK. Festivos de Colombia de lunes a viernes, 2024–2030. | **solo SELECT** |
| `public.actualizar_campos_dpto(p_id uuid, p_cambios jsonb)` | RPC de guardado por campo (ver §5). `security invoker`, ejecutable solo por `authenticated`. Revisada 2026-11-24: correcta. | execute |
| `public.normalizar_genero(text)` | Convierte cualquier escritura de género a `MEN`/`WOMEN`/`UNISEX`/`KIDS`. Desconocido → MAYÚSCULAS, no se borra. | — |
| `trg_dpto_tecnico_bloqueo_diseno` | BEFORE UPDATE: rechaza desde la web cambios al precinto y, en filas `MSTMUE…`, a los campos de Diseño (§6.4). Deja pasar la sincronización autorizada (`app.sync_diseno`). Scripts 10 y 11. | — |
| `public.actualizar_desde_diseno(p_ids uuid[], p_aplicar bool)` | Botón "🔄 Actualizar desde Diseño": compara (`false`) o copia (`true`) desde `prendas` los campos 3–6 y 8–13. Copia en el servidor; nunca borra con un vacío de Diseño; no toca FOTO, PRECINTO ni DISEÑADOR. `security definer`, solo `authenticated`. Script 11. | execute |
| `public.guardar_medidas_auditoria(p_auditoria_id bigint, p_medidas jsonb)` | Auditorías: borra e inserta las medidas en **una sola transacción** (o todo o nada). `security invoker`: aplica las políticas RLS de `auditoria_medidas`. La usan `auditorias/auditoria.html` y `revision3.html`. Script 12. | execute |
| `public.guardar_detalle_auditoria(p_auditoria_id, p_cantidades, p_defectos, p_pruebas, p_solo_pruebas)` | Auditorías: reemplaza cantidades, defectos y pruebas en **una sola transacción**. `null` = no tocar esa parte; `p_solo_pruebas` = reemplazar solo esas pruebas (procesos externos de revision3). Verifica permiso con `es_equipo_auditoria()`. La usan `auditoria.html`, `revision3.html` y `proceso.html`. Scripts 13 y 18. | execute |
| **Permisos de auditorías** (script 18, 2026-11-26) | Las auditorías se hacen **en equipo**: **editar/continuar/finalizar** (tabla `auditorias` y sus hijas cantidades, defectos, medidas, pruebas, evidencias) lo puede **cualquier auditora o jefe activo** de `auditoria_usuarios` (`es_equipo_auditoria()`), no solo la asignada. **Eliminar** sigue restringido a la auditora asignada, quien la programó o un jefe; `agenda.html` elimina **primero la auditoría** y la base borra el contenido en cascada (`ON DELETE CASCADE`), así que sin permiso no se borra nada. **Nunca** volver a borrar el contenido antes que la auditoría. Personas de otras áreas solo ven. | — |
| Publicación `supabase_realtime` | Desde el script 14 incluye `public.dpto_tecnico` (tiempo real de patronaje). `prendas` **no** está, a propósito (§10, 1.4). | — |
| Storage bucket `inventario-fotos` | Fotos del inventario de Diseño (desde 3.1a). Público para leer (como los demás; ver 3.2); solo `authenticated` sube; nadie modifica ni borra desde la web. Límite 2 MB, solo imágenes. Script 15. | — |
| `trg_prendas_sin_base64` | BEFORE INSERT/UPDATE OF `fotoUrl` en `prendas`: rechaza fotos en base64 (`data:`). Aplica a todos, también al SQL Editor. Script 17. | — |
| Triggers de género | `trg_prendas_genero` (prendas.genero) y `trg_dpto_tecnico_genero` (dpto_tecnico.datos[3]), BEFORE INSERT/UPDATE. | — |
| esquema `respaldo` | Copias de seguridad: `dpto_tecnico_20261023`, `prendas_20261023`, `genero_prendas_20261125`, `genero_dpto_tecnico_20261125`, `genero_historico_20261125`, `fotos_prendas_20261125` (las 345 fotos base64 antes de migrarlas; ver vuelta atrás en `sql/16`). No expuesto por la API. | — |
| **Simulador de costos** (script 19, 2026-12-15) | `sim_pvp_opciones` (script 20: lista de PVP, **una fila por precio** por sublínea + género; `''` = cualquier género; leer todos, editar solo `es_editor_costeo()`; reemplazó a `sim_rangos_pvp`), `sim_simulaciones` (simulaciones guardadas con copia de parámetros; autor y fecha los pone el trigger `trg_sim_simulaciones_sello`; cambiar/borrar solo autor o editor de costeo. **Editar** (2026-12-23) actualiza la misma fila con `.eq('actualizado_en', …)` como bloqueo optimista y conserva los parámetros de ese día; "Recalcular" usa los de hoy y crea otra fila) y bucket `simulador-fotos`. Parámetros: `prod_parametros`, `prod_nacionalizacion`, `wip_margenes_minimos`. | lectura/escritura |
| **Pre-órdenes** (script 23, 2026-12-22) | `preordenes`: una fila por pre-orden. La página envía solo `sim_id`, cantidad, SKU y campos manuales; el trigger `trg_preordenes_preparar` copia del simulador precio (Costo FOB), PVP, margen y el cuadro completo (`simuladores`, congelado), y calcula unidades, `valor_oc` = Σ cantidad × precio, anticipo y balance. Una sola moneda por pre-orden, máx. 6 referencias, PO única. `fotos_manuales` (script 24): `{"<sim_id>": [enlaces]}`, solo para simulaciones sin imagen, máx. 3 cada una, archivos en `simulador-fotos` con prefijo `PREORDEN_`. `version` = bloqueo optimista: actualizar siempre con `.eq('version', …)`. `preorden_opciones` (script 25): listas de Desarrollador y Colección; sugieren, no obligan; agrega cualquiera, quita el autor o editor de costeo. **Los nombres de personas van solo en la base, nunca en el repo (es público).** `pct_distribuidores` (script 31, 2026-12-30): 0.3 = 30 %; se guarda la proporción exacta; % Venta directa y las unidades de cada canal no se guardan (salen de ella y de la cantidad total). El precio con IVA es el Precio de compra por unidad + IVA (tasa congelada en `simuladores`), NO sobre el Valor O.C. Cambiar/borrar: autor o editor de costeo. | lectura/escritura |
| **Comercio exterior** (script 21, 2026-12-18) | `comex_embarques` (una fila por embarque del "Informe de Importaciones & Exportaciones" de Drive; `estado` = `activa` (pestañas Importaciones, CI Blu, Exportaciones EE.UU./Mexico/Aruba, enviadas juntas con `_hoja`) o `finalizada` (Consolidado finalizado: su col. A es la pestaña de origen); `tipo_operacion` Importación (llega a Colombia; CI Blu = pago al proveedor por un tercero) / Exportación (origen → EE.UU., México o Aruba) y `destino` se deducen de la pestaña; fechas ya convertidas con `comex_fecha()`, texto original en `crudo`, fechas ilegibles en `errores`). Se REEMPLAZA completo por estado en cada sincronización con `comex_reemplazar` (atómica; rechaza arreglos vacíos). Entrada externa: `comex_cargar(token, estado, filas)` desde Apps Script (`apps_script/comex_sync.gs`), con token cuya huella SHA-256 está en `comex_config` (sin políticas = invisible). Token nuevo: `select comex_nuevo_token();` en el SQL Editor. Bitácora: `comex_sincronizaciones`. | **solo SELECT** |
| Storage bucket `dpto-tecnico` | Fotos y PDFs de auditoría (`getPublicUrl`, bucket público; pasar a privado quedó en pausa, ver §10, 3.2). | — |

### Mapa del arreglo `dpto_tecnico.datos` (índices 0–29)

```
0 FOTO (URL)            10 TIPO DE MUESTRA        20 SALIDA HÚMEDO
1 FECHA DE INGRESO      11 PINTA (color)          21 RESULTADO ("Cumple"/"No Cumple"/otros)
2 DISEÑADOR             12 CANTIDAD               22 MOTIVO 1
3 GÉNERO (lista)        13 DESCRIPCIÓN PRENDA     23 MOTIVO 2
4 PROVEEDOR             14 ESTADO (calculado)     24 MOTIVO 3
5 PAÍS                  15 MEDICIÓN (fecha)       25 FECHA FINAL
6 COLECCIÓN             16 FECHA ENTREGA AUDIT.   26 LEAD TIME ENTREGA (calculado)
7 PRECINTO              17 AUDITOR                27 LEAD TIME GENERAL (calculado)
8 NOMBRE / REFERENCIA   18 LEAD TIME AUD (calc.)  28 TIPO (calculado/derivado)
9 TALLA                 19 INGRESO HÚMEDO         29 PDF AUDITORÍA (URL)
```

En `patronaje.html` la tabla HTML tiene una columna extra (checkbox) al inicio: la celda `td[i+1]` = `datos[i]`.
`COLUMNAS_CALCULADAS = {14, 18, 26, 27, 28}`.

**Estado:** se deriva de las fechas → sin fechas = Pendiente; con MEDICIÓN = Modelado;
con FECHA ENTREGA AUDITORÍA = Asignado; con FECHA FINAL = Finalizado.

## 4. Convenciones de negocio

- **Precinto:** `MSTMUE` + número, siempre en MAYÚSCULAS. `SIN PRECINTO` es un comodín legítimo
  (insumos, strike offs, pruebas de lavado) y se repite mucho.
- **Un precinto puede repetirse** en `dpto_tecnico` (segundas rondas). NO agregar restricción `unique`;
  la página solo avisa y pregunta al importar.
- **El precinto es el código de enlace con el inventario:** al importar desde Diseño se copian 14 campos
  de `prendas` (incluida la referencia). La copia es única: si Diseño corrige después, patronaje no se entera.
- **Género:** solo `MEN`, `WOMEN`, `UNISEX`, `KIDS` (decidido 2026-11-25). La base lo normaliza sola por
  trigger; formulario.html y patronaje.html ofrecen exactamente esas opciones (en patronaje,
  constante `GENEROS`).
- **Lead time** = días hábiles contando inicio y fin, **sin sábados, domingos ni festivos** (tabla `festivos`).
  Coincide con `DIAS.LAB` del Excel original (verificado 1.070/1.070).
  - Lead time completo (reportes) = FECHA DE INGRESO → FECHA FINAL.
  - Lead time auditoría = MEDICIÓN → FECHA ENTREGA AUDITORÍA.
- **Cantidad:** si está vacía cuenta como 1 unidad en reportes.
- **Proveedores:** formato `NOMBRE/PAIS`. El reporte unifica mayúsculas, tildes (conserva Ñ) y espacios
  alrededor de `/`.
- **Histórico:** todo lo del histórico cuenta como **Finalizado** y se consolida con el sistema
  (sin categoría ni interruptor aparte). El reporte ignora filas del histórico con ingreso ≥ `2026-08-01`
  para no contar doble. Las muestras del sistema anteriores a agosto sí se suman.

## 5. Reglas técnicas que NO se pueden romper

Cada una corrige un bug real que causaba pérdida de datos o cifras erróneas.

1. **Guardado por campo, nunca la fila completa.** `patronaje.html` calcula los campos que el usuario
   cambió (`calcularCambios(local, base)`) y llama `client.rpc('actualizar_campos_dpto', ...)`. La función
   SQL bloquea la fila (`FOR UPDATE`) y aplica solo esos índices. Enviar el arreglo completo con
   `.update({datos})` reintroduce el bug de "lo guardé y desapareció" (un usuario pisaba a otro).
2. **No pasar datos del servidor por el DOM para luego reenviarlos.** El DOM pierde valores
   (un `<select>` sin la opción, un `<input type="date">` con formato raro). Los select de RESULTADO y
   GÉNERO agregan dinámicamente cualquier valor desconocido; las fechas no ISO se muestran como `<input type="text">`.
3. **Fechas como fecha local:** usar `fechaLocal('AAAA-MM-DD')` → `new Date(y, m-1, d)`.
   **Nunca** `new Date('2026-03-16')` (se interpreta UTC y en Colombia cae el día anterior).
4. **Escapar todo lo que va a `innerHTML`:** `esc()` para texto/atributos, `urlSegura()` para `href`/`src`
   (solo `https://` o `data:image|application/pdf`).
5. **Concurrencia acotada:** usar `enLotes(items, limite, tarea)` con `Promise.allSettled`; no lanzar
   cientos de peticiones a la vez.
6. **Nunca tragarse errores de Supabase.** Siempre desestructurar `{ data, error }` y manejar `error`.
   Un error de red no es "no existe".
7. **Reintento ante token:** `conReintentoSesion()` reintenta si el error es de JWT
   ("JWT issued at future", PGRST301/302/303): espera 2 s, reintenta, luego `refreshSession()`.
   Seguro porque el servidor rechaza antes de escribir.
8. **Autoguardado** 5 s después de la última edición; se pausa si un guardado falla
   (`window.ultimoGuardadoFallo`) hasta un guardado manual exitoso.
9. **Sesión:** `sesion.js` cierra por cambio de día o 4 h de inactividad, pero antes llama
   `window.guardarAntesDeSalir()`; si no se pudo guardar, **no cierra**. La página expone
   `window.sbCliente` para que `sesion.js` reutilice el mismo cliente de Supabase.
10. **Supabase devuelve máximo 1000 filas** por consulta: paginar con `.range()` (ver `traerTodo()` en
    formulario.html y la carga de reportes).
11. **Logging:** `console.error/warn` con prefijo de módulo (`[guardar]`, `[importar]`, `[sesion]`,
    `[reportes]`, `[festivos]`, `[historial]`), no `print`/`console.log` sueltos.
12. **Nunca reemplazar la fila completa después de guardar** (bug corregido 2026-11-24). Si otra persona
    cambió campos de la fila, `despuesDeGuardar` reemplaza **solo esas celdas** y **nunca la celda con el
    cursor** (`document.activeElement`). Reemplazar la fila (`replaceWith`) sacaba del DOM la celda donde
    el usuario escribía y lo que tecleaba después se perdía sin aviso.
    - Copiar colecciones vivas con `Array.from(tr.children)` antes de mover celdas (si no, los índices se corren).
    - Los manejadores de celda buscan su fila al momento del evento (`alEditarCelda` → `e.currentTarget.closest('tr')`),
      nunca guardan una referencia a la fila de cuando se crearon.
13. **Los valores de catálogo se normalizan en la base, no solo en la página.** Un trigger es la única puerta
    que cubre todos los caminos de entrada (formulario, importación, celda editable, Excel). Las páginas
    además muestran listas cerradas con los mismos valores. Ejemplo: género (§3, §4).
14. **Tiempo real en patronaje:** todo cambio remoto se aplica con `aplicarFilaRemota` →
    `despuesDeGuardar(tr, tr._base, remoto)` (nunca reemplazar la fila ni pisar ediciones locales). Los eventos
    que llegan antes de que la tabla termine de dibujarse van a `colaTiempoReal` (se aplican en
    `marcarTablaLista`). Antes de pintar una fila insertada, revisar `filaPorId(id)`: el aviso en tiempo real
    puede llegar antes que la respuesta del insert.

## 6. Flujo de un precinto

1. `formulario.html` registra la muestra en `prendas` (valida duplicado con `ilike` y pasa a mayúsculas).
2. En `patronaje.html` → "Importar desde Diseño": se pegan precintos, `buscarPrecintoEnDiseno` los busca
   en `prendas`, avisa cuáles ya están en `dpto_tecnico` y cuáles no existen.
   Si el precinto está repetido en `prendas`, toma el registro más reciente por `fechaServidor`.
3. `agregarAPatronajeMulti` sube la foto a Storage (máx. 4 en paralelo), copia 14 campos al arreglo
   `datos` e inserta en `dpto_tecnico`. Las filas nuevas se pintan arriba **sin recargar toda la tabla**
   (recargar borraría ediciones sin guardar).
4. **Bloqueo de campos de Diseño** (decidido 2026-11-25):
   - El PRECINTO no se edita nunca en patronaje (solo entra importando desde Diseño).
   - En filas con precinto `MSTMUE…` no se editan los campos copiados del inventario
     (`CAMPOS_DISENO` = 0, 3–13: foto, género, proveedor, país, colección, precinto, referencia,
     talla, tipo de muestra, pinta, cantidad, descripción). Se corrigen en Diseño y se traen con
     **"🔄 Actualizar desde Diseño"** (vista previa → confirmar).
   - **DISEÑADOR (2) es libre:** en Diseño `registradoPor` es quien *registró* la muestra, no quien la
     diseñó. La importación lo pre-llena como sugerencia; ni el bloqueo ni la sincronización lo tocan.
   - "Fila Manual" crea la fila con `SIN PRECINTO` (referencias sin precinto) y ahí sí se llena todo a mano.
   - La base aplica lo mismo con `trg_dpto_tecnico_bloqueo_diseno` (solo para el rol `authenticated`;
     el SQL Editor puede corregir).

## 7. reportes_patronaje.html

Solo lectura. Carga `festivos` → `dpto_tecnico` (paginado) → `dpto_tecnico_historico` (paginado, convertido
al mismo arreglo de 30 con `historicoADatos`). Todo pasa por `normalizar()` y se filtra en memoria.
Usa Chart.js 4.4.1 (CDN). Filtros por selects, fechas y clic en gráficos (`alternarFiltro`).
Selector Unidades/Muestras (los gráficos de "Unidades por mes" y "por colección" siempre suman Cantidad).
Si el histórico no carga, muestra un aviso rojo (cifras incompletas).

## 8. Cómo probar

- No hay tests automatizados. Probar en una rama y con **Live Server** de VS Code (no `file://`, porque
  `sesion.js` es módulo ES).
- La página local se conecta a la **base real**: usar filas de prueba (ej. precinto `PRUEBA-001`) y borrarlas.
- Para verificar sin red: servir la carpeta y reemplazar los `<script>` de CDN por mocks de
  `window.supabase.createClient` / `Chart` (así se probaron los cambios con Playwright + Chromium).
- Comprobar en la consola del navegador que la versión es la nueva:
  `typeof guardarAntesDeSalir === 'function'` y `typeof alEditarCelda === 'function'`.
- Casos mínimos tras tocar el guardado:
  - dos usuarios editan columnas distintas de la misma fila y ambos cambios persisten;
  - A sigue escribiendo mientras corre el autoguardado y B cambia otra columna de esa fila → no se pierde
    texto, el cursor no sale de la celda y el cambio de B aparece;
  - RESULTADO = `CANCELADO` sobrevive a editar otra celda;
  - lunes→viernes sin festivo = 5.
- SQL: probar primero en una transacción que se aborte sola al final
  (`do $$ begin raise exception 'RESULTADO: %', (...); end $$;`) para ver el resultado sin dejar rastro.

## 9. Despliegue y SQL

- Subir a `main` (o rama + PR). Esperar el check verde de "pages build and deployment" en Actions
  (si se suben archivos en tandas seguidas, GitHub cancela el despliegue anterior: es normal).
  Pedir a los usuarios **Ctrl + Shift + R**.
- Si un cambio de HTML depende de un objeto SQL nuevo, **ejecutar el SQL primero**.
- Cambios de esquema: scripts idempotentes (`create ... if not exists`, `drop policy if exists`),
  dentro de `begin/commit` cuando modifican datos, con respaldo en el esquema `respaldo`, con una consulta
  de verificación al final y con instrucciones para volver atrás. Se guardan en `/sql/`.
  El usuario los ejecuta en el SQL Editor de Supabase, o los aplica Claude con el conector si el usuario
  lo autoriza (el conector pide confirmación en Supabase para cualquier escritura).
- Scripts ya aplicados (en orden): `01_respaldo_y_diagnostico`, `02_guardado_por_campo`,
  `04_prueba_guardado`, `05_tabla_historico`, `06_carga_historico_2026_01_a_07`, renombrado de 4 proveedores,
  borrado de 6 duplicados histórico↔sistema, `07_festivos`, `08_historial_cambios_dpto` (2026-11-24),
  `09_unificar_genero` (2026-11-25), `10_bloqueo_campos_diseno` (2026-11-25), `11_actualizar_desde_diseno` (2026-11-25), `12_guardar_medidas_auditoria` (2026-11-25), `13_guardar_detalle_auditoria` (2026-11-25), `14_tiempo_real_dpto_tecnico` (2026-11-25), `15_bucket_inventario_fotos` (2026-11-25), `16_respaldo_fotos_prendas` + migración de fotos (2026-11-25), `17_candado_fotos_base64` (2026-11-26), `18_auditorias_en_equipo` (2026-11-26), `19_simulador_costos` (2026-12-15), `20_pvp_opciones_simulador` (2026-12-15, 100 precios), `21_comercio_exterior` (2026-12-18, carga inicial 12 activas + 80 finalizadas). (`03_seguridad_rls` no fue necesario.) `23_preordenes` (2026-12-22), `24_foto_manual_preorden` (2026-12-23), `25_listas_preorden` (2026-12-23), `31_canales_preorden` (2026-12-30).
- **Versión de la librería de Supabase:** fijada en `2.119.2`. Para cambiarla, reemplazar `supabase-js@2.119.2`
  en **todos** los archivos (comprobar con `grep -rn "supabase-js@" --include=*.html --include=*.js .`),
  probar en una rama y publicar todo junto. Nunca volver a `@2` ni a la dirección sin versión.
- Accesos: GitHub y Supabase deben estar conectados con las cuentas de **Monastery**
  (`mauriciolibradomonastery`). Si la pantalla de autorización muestra "Alfillabs", el navegador tiene
  abierta otra cuenta: usar ventana de incógnito.

## 10. Plan de trabajo (organizado el 2026-11-25)

Cifras tomadas de la base el 2026-11-25. Ir fase por fase; dentro de cada fase, en orden.

### Fase 0 · Operación (lo hace el equipo, sin código)
| # | Tarea | Tamaño | Quién |
|---|---|---|---|
| 0.1 | Revisar con "🔄 Actualizar desde Diseño" las **81 diferencias en 59 muestras** y aplicar las correctas. Casos dudosos (ej. MSTMUE11216 PALICK vs PROTO PRECOTEX) se corrigen primero en Diseño. | 1 sesión | Patronaje + Diseño |
| 0.2 | **8 precintos MSTMUE que no existen en Diseño**: registrarlos o corregir el número. Filas manuales con precinto raro (`2 UNIDADES`, `APL327`, `11369`) → corregir con un administrador. | 8 + 3 filas | Diseño / admin |
| 0.3 | **9 prendas sin género** en el inventario: completarlas en el formulario. | 9 filas | Diseño |
| 0.4 | **2 muestras con ingreso en 2025** (MSTMUE9521 2025-12-15, MSTMUE5383 2025-10-20): corregir el año (FECHA DE INGRESO sí es editable). | 2 filas | Patronaje |
| 0.5 | **Diciembre:** confirmar en `festivos` los festivos de 2027 (cargados hasta 2030). | 5 min | Mauricio |
| 0.6 | Decidir la fórmula de **LEAD TIME GENERAL** (hoy copia LEAD TIME AUD). | decisión | Mauricio |

### Fase 1 · Proteger datos (código, prioridad alta)
| # | Tarea | Por qué | Decisión pendiente |
|---|---|---|---|
| ~~1.1~~ | ✅ **Hecho 2026-11-25.** Medidas atómicas (script 12) y "Siguiente"/"Finalizar" no avanzan si algo no se guardó. Una auditoría la llena una sola persona. | — | Confirmar en el uso diario |
| ~~1.1b~~ | ✅ **Hecho 2026-11-25.** Cantidades, defectos y pruebas atómicos (script 13) en `auditoria.html`, `revision3.html` y `proceso.html` (este último ya no finaliza si las pruebas fallan). No queda ningún `delete()`+`insert()` suelto en auditorías. | — | — |
| ~~1.2~~ | ✅ **Hecho 2026-11-25.** Tiempo real en patronaje (script 14 + página): cambios, filas nuevas y borradas de otras personas aparecen solos; respeta ediciones locales y la celda con el cursor; cola durante la carga; resincroniza al reconectar o al volver de suspensión; indicador 🟢/🔴. Hasta 5 personas a la vez. | — | — |
| ~~1.4~~ | ✅ **Decidido 2026-11-25: NO.** Diseño ve los cambios de otros al recargar. Se retiró la suscripción a `prendas` de `dashboard.html`, `reportes.html` y `salidas.html` (nunca funcionó: `prendas` no está en `supabase_realtime`). La presencia (`room-bodega`) y `crearRecargaAgrupada` se conservan; `reportes.html` ya no carga `utilidades.js`. | — | — |
| ~~1.3~~ | ✅ **Hecho 2026-11-25.** Retirado "📤 Importar Histórico" (botón, input oculto y `procesarExcelImportado`). La librería XLSX se conserva para "📥 Exportar Excel". | — | — |

### Fase 2 · Higiene (un solo paquete pequeño)
| # | Tarea |
|---|---|
| ~~2.1~~ | ✅ **Hecho 2026-11-25.** `@supabase/supabase-js` fijado en **2.119.2** en los 20 lugares (18 HTML + las 2 copias de `sesion.js`). Antes: 16 con `@2` y 4 sin versión (`index`, `menu`, `formulario`, `reportes`), que habrían saltado solos a una v3. |
| ~~2.2~~ | ✅ **Hecho 2026-11-25.** `public/` (Firebase, proyecto `inventario-monastery`) reemplazada por 6 redirecciones a las páginas actuales: nadie puede registrar muestras en la base vieja por un marcador antiguo. Queda en el historial de Git (commit 268001b). |
| ~~2.2b~~ | ✅ **Hecho 2026-11-26.** Mauricio eliminó el proyecto Firebase `inventario-monastery`. Ya no existe ninguna base vieja donde se pueda leer o escribir. |
| ~~2.3~~ | ✅ **Decidido 2026-11-25: lo corrige Diseño a mano, NO se toca desde el código ni con SQL.** Diagnóstico entregado en Excel: 54 precintos repetidos (108 registros); 48 vienen de una carga masiva del 16/09/2026 12:00 sin fecha de ingreso (copia anterior con salida registrada), 5 con referencias distintas (MSTMUE11340, MSTMUE1758, MSTMUE9149, MSTMUE9267, MSTMUE9779) y 1 posible doble registro. Regla: un precinto se reutiliza cuando la muestra sale y vuelve a entrar. |

### Fase 3 · Rendimiento y seguridad
| # | Tarea |
|---|---|
| ~~3.1a~~ | ✅ **Hecho 2026-11-25.** Fotos nuevas a Storage (bucket `inventario-fotos`, script 15) con la función compartida `subirFotoInventario` (`utilidades.js`): la usan `formulario.html` y la edición en `dashboard.html` y `salidas.html`. En `prendas.fotoUrl` queda solo el enlace. Si la subida falla, no se registra/guarda nada (nunca vuelve a base64). |
| ~~3.1b~~ | ✅ **Hecho 2026-11-25.** Las **345 fotos** en base64 migradas a `inventario-fotos` (respaldo previo con `sql/16`; página temporal `migrar_fotos_inventario.html`, ya retirada, queda en el historial de Git). Verificado: 0 base64, 345 archivos JPEG con el mismo tamaño en bytes que el original. La columna `fotoUrl` pasó de ~9 MB a 41 kB. |
| ~~3.1c~~ | ✅ **Hecho 2026-11-26.** Trigger `trg_prendas_sin_base64` (script 17): rechaza cualquier `fotoUrl` que empiece por `data:` con un mensaje claro ("Recarga la página con Ctrl+Shift+R"). No toca registros existentes. Para usar la vuelta atrás de `sql/16`, desactivarlo primero. |
| 3.2 | ⏸ **Decidido 2026-11-26: NO por ahora.** Pasar los 5 buckets (`dpto-tecnico`, `inventario-fotos`, `auditorias-evidencias`, `fotos-referencias`, `wips-archivos`) a privados con `createSignedUrl` exige cambiar casi todas las páginas y convertir los enlaces ya guardados. Riesgo práctico bajo: el contenido no es sensible, los enlaces no se comparten fuera, nadie sin sesión puede listar archivos (políticas de `storage.objects` solo para `authenticated`) y los nombres llevan marca de tiempo + código aleatorio. **Retomar** si se guardan documentos sensibles (costos, contratos, datos personales) o si se comparten enlaces con terceros. |

### ✅ Resueltos
- 2026-11-26 · Agenda: eliminar una auditoría ya no puede dejarla vacía (se elimina la auditoría primero; el contenido cae en cascada).
- 2026-11-26 · Auditorías en equipo (script 18): cualquier auditora o jefe puede continuar y finalizar una auditoría asignada a otra. Eliminar sigue restringido.
- 2026-11-26 · Proyecto Firebase `inventario-monastery` eliminado (la versión vieja ya no tiene base de datos).
- 2026-11-26 · Candado en la base contra fotos en base64 en el inventario (script 17).
- 2026-11-25 · Las 345 fotos viejas del inventario migradas a Storage: el inventario ya no descarga ~9 MB de fotos al cargar.
- 2026-11-25 · Fotos nuevas del inventario van a Storage (script 15 + `subirFotoInventario`); ya no entra base64.
- 2026-11-25 · Precintos repetidos en `prendas`: diagnóstico entregado; la persona que registra en Diseño los corrige.
- 2026-11-25 · Carpeta `public/` con la versión vieja de Firebase reemplazada por redirecciones.
- 2026-11-25 · Retirada la suscripción Realtime a `prendas` en Diseño (nunca funcionó; decisión: no se necesita).
- 2026-11-25 · Librería de Supabase fijada en 2.119.2 en todas las páginas (ya no cambia sola).
- 2026-11-25 · Tiempo real en patronaje (script 14): la tabla se actualiza sola con lo que guardan los demás.
- 2026-11-25 · Retirado "📤 Importar Histórico" de patronaje (ya no se usaba; borraba ediciones sin guardar).
- 2026-11-25 · Auditorías: cantidades, defectos y pruebas en una sola transacción (script 13); proceso.html no
  finaliza si las pruebas no se guardaron.
- 2026-11-25 · Auditorías: medidas en una sola transacción (script 12); "Siguiente"/"Finalizar" revisan el error
  de cada parte y no avanzan si algo falla; revision3 guarda color y número de prenda en sus columnas reales.
- 2026-11-25 · Botón "🔄 Actualizar desde Diseño" (script 11) y DISEÑADOR liberado del bloqueo.
- 2026-11-25 · Filtros de catálogo (GÉNERO, ESTADO, RESULTADO, TIPO) por igualdad: filtrar MEN ya no trae WOMEN.
  Importación usa `fechaServidor` para el más reciente.
- 2026-11-25 · Precinto y campos de Diseño bloqueados en patronaje (página + trigger, script 10).
  Retirado el botón "Migrar archivos".
- 2026-11-25 · Género unificado en `prendas`, `dpto_tecnico` y histórico (script 09). Los filtros
  "Solo Women/Men" de `reportes.html` ahora incluyen las ~1.760 prendas que estaban como FEMENINO/MASCULINO.
- 2026-11-24 · Historial de cambios de `dpto_tecnico` (script 08).
- 2026-11-24 · Texto perdido al escribir durante el autoguardado (§5.12).

### Cómo investigar un "lo guardé y desapareció"
1. Pedir hora, precinto y qué estaba haciendo la persona.
2. Mirar el valor actual en `dpto_tecnico` y su historia en `dpto_tecnico_cambios`
   (consultas de uso al final de `sql/08_historial_cambios_dpto.sql`).
3. Si el historial no muestra el cambio → nunca llegó a la base (problema en la pantalla o pestaña vieja).
   Si muestra que alguien lo vació → quién y cuándo.
4. Cruzar con los logs de la API (`edge_logs`) para ver si hubo errores 4xx/5xx a esa hora.

## 11. Forma de trabajar con el usuario

- Ir **paso a paso**: un paso, el usuario lo ejecuta y confirma, luego el siguiente.
- Entregar archivos **completos** listos para reemplazar (no fragmentos sueltos para pegar), indicando
  la carpeta exacta donde va cada uno.
- Antes de un cambio de datos, ofrecer una consulta de diagnóstico de solo lectura.
- Código con manejo de errores, logging con prefijo y comentarios que expliquen el porqué.
- Publicar en `main` solo con autorización explícita del usuario.
- **Cada vez que se modifique un `.html`, entregarle al usuario el archivo completo** (con su carpeta),
  idéntico a lo publicado en GitHub: él guarda en su escritorio la última versión de cada archivo.
- Ir **un paso a la vez**: no empezar el siguiente paso del plan hasta que el usuario confirme que el
  anterior quedó funcionando.
