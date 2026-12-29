# Módulo Comercio Exterior · Documentación técnica

Tablero de **lead time de importaciones y exportaciones** para el área de Comercio Exterior.
Lee el "Informe de Importaciones & Exportaciones" de Google Drive y muestra en qué etapa
está cada embarque, cuánto se demora cada etapa y qué embarques van atrasados.

> Última actualización: 2026-12-18 (tarde: aduana retirada, tarjetas como filtro, 8 desfases) · Producción: `main` → GitHub Pages
> URL: `https://mauriciolibradomonastery.github.io/muestras_dise-o/COMERCIO_EXTERIOR/index_comex.html`

---

## 1. Arquitectura

```
Google Drive (Informe, solo lectura)
        │  cada 5 min (activador) o botón ⚡ (doPost)
        ▼
Apps Script  apps_script/comex_sync.gs   (cuenta monastery.com.co)
        │  RPC comex_cargar(token, estado, filas)   ← TOKEN_SYNC secreto
        ▼
Supabase  public.comex_embarques  (RLS: solo SELECT para authenticated)
        │  supabase-js, paginado de 1000 en 1000
        ▼
GitHub Pages  COMERCIO_EXTERIOR/*.html   (todo el cálculo ocurre en el navegador)
```

**Por qué así:**
- **El Excel sigue siendo la fuente de verdad.** El equipo no cambia su forma de trabajar y la página nunca escribe en Drive.
- **Supabase es una copia** que se reemplaza completa en cada sincronización. Si algo falla, la siguiente sincronización la deja bien (es idempotente).
- **Los cálculos se hacen en el navegador** (medianas, P90, semáforos). Así, cambiar una regla es solo cambiar el HTML: no hay que migrar SQL.

## 2. Archivos

| Archivo | Qué hace |
|---|---|
| `COMERCIO_EXTERIOR/index_comex.html` | Login propio del área. Si ya hay sesión, redirige al tablero. Fondo: foto de Unsplash (Albert Stoynov). |
| `COMERCIO_EXTERIOR/comercio_exterior.html` | Tablero principal: pestañas Activas, Finalizadas, Calidad de datos, Cómo se calcula y el enlace a la Guía. |
| `COMERCIO_EXTERIOR/desfases.html` | Cuadro de desfases: 8 desfases fijos entre fechas del informe + ciclo total, con promedio y mediana arriba. |
| `COMERCIO_EXTERIOR/guia.html` | Guía de lectura para usuarios: Activas, Finalizadas y Cuadro de desfases (sin capturas ni nombres reales, ver §8). Actualizarla cuando cambien las reglas. |
| `comercio_exterior.html` (raíz) | Solo redirige al login del módulo (enlace antiguo). |
| `apps_script/comex_sync.gs` | Sincronizador Drive → Supabase. **Se instala en script.google.com**, no se sirve desde Pages. |
| `sql/21_comercio_exterior.sql` | Tablas, RLS y funciones. Es idempotente. |

Todas las páginas cargan `../sesion.js` con `data-login="index_comex.html"` y `../utilidades.js` (`crearLogger`, `esc`).

## 3. Fuente: el informe de Drive

- **Id:** `1klwziYdwd7z5q1UjPBwFTFnPxZdUwRPbt37vImNBDZU`. Es de otra área, así que solo se lee.
- **Activas (5 pestañas):** se envían juntas en una sola carga.

| Pestaña | `tipo_operacion` | `destino` | Significado |
|---|---|---|---|
| Importaciones | Importación | Colombia | Pedido del exterior que llega a Colombia |
| CI Blu | Importación | Colombia | Igual, pero se trae o se paga al proveedor por medio de un tercero |
| Exportaciones EE.UU. / Mexico / Aruba | Exportación | Estados Unidos / México / Aruba | Producto que viaja desde su origen (China, Perú, Colombia…) a ese país |

- **Finalizadas:** la pestaña `Consolidado finalizado`. Su columna A dice de qué pestaña venía el embarque y la B el país.
  - Allí, "Fecha estimada de llegada a la bodega" es la fecha **REAL** de llegada (confirmado por el usuario).
  - Al consolidado le faltan varias columnas de fecha que sí existen en las activas (documentos corregidos, liberación DIAN, levante, salida transporte). Por eso `desfases.html` oculta los desfases que no se pueden calcular y los nombra en el hallazgo.
- **Regla de negocio:** el Excel es un **consecutivo de tareas**. Una tarea sin fecha está pendiente, y una fecha en el futuro significa que esa tarea está programada.

## 4. Supabase (proyecto `emljzsxypeqecevffmwr`)

### Tablas
- **`comex_embarques`:** una fila por embarque.
  - `estado` vale `activa` o `finalizada`.
  - Las fechas ya vienen convertidas a `date` por `comex_fecha()`.
  - `crudo` (jsonb) guarda el texto original de la fila. Lo usan `desfases.html` y la columna Observaciones.
  - `errores` (jsonb) lista las fechas que no se pudieron leer.
- **`comex_sincronizaciones`:** registro de cada carga (estado, filas, origen `apps_script` o `sql`, fecha).
- **`comex_config`:** guarda la huella SHA-256 del token. No tiene políticas, así que nadie la puede leer desde la web.

### Funciones
| Función | Acceso | Uso |
|---|---|---|
| `comex_cargar(token, estado, filas)` | anon, authenticated | Entrada desde Apps Script. Valida el token y llama a `comex_reemplazar`. |
| `comex_reemplazar(estado, filas, origen)` | nadie (security definer) | Reemplaza todo un `estado` en una transacción. Rechaza arreglos vacíos, para que un fallo de lectura no borre la tabla. |
| `comex_nuevo_token()` | solo SQL Editor | Genera un token nuevo y guarda su huella. Se ejecuta con `select public.comex_nuevo_token();`. |
| `comex_fecha`, `comex_numero`, `comex_via`, `comex_pais`, `comex_operacion`, `comex_destino` | internas | Normalizan textos del Excel (fechas como `15-feb-26`, vías, países). |

**RLS:** `authenticated` solo puede hacer SELECT y nadie escribe desde la web.

## 5. Sincronización (Apps Script)

- **Instalación:** está instalado en la cuenta monastery.com.co del usuario.
  - El token va en *Propiedades del script*, con la clave `TOKEN_SYNC`.
  - `instalarActivador()` crea el activador cada 5 minutos (`CONFIG.MINUTOS_ENTRE_SINCRONIZACIONES`).
- **Botón ⚡ Sincronizar ahora:**
  1. La página hace un POST a la web app (`URL_SINCRONIZAR` en `comercio_exterior.html`) con el JWT de la sesión de Supabase.
  2. `doPost` valida ese JWT contra `/auth/v1/user` y limita a una sincronización por minuto (CacheService).
  3. La web app está desplegada con acceso "Cualquiera". Eso es seguro porque sin un JWT válido no hace nada.
- **Recarga de la página:** cada 5 minutos, solo si la pestaña está visible, y enseguida al volver a la pestaña (`recargarSiHaceFalta`). Si una carga falla, se reintenta a los 30 segundos.
- **Sello de la cabecera:** dice "hace N min". Pasados 30 minutos distingue dos casos (`pintarSello`):
  - "el sincronizador no ha corrido": al leer la base, la última corrida ya tenía más de 30 minutos. Revisar Apps Script → Ejecuciones.
  - "esta pantalla está desactualizada": el dato estaba al día cuando se leyó, pero la página no ha podido volver a leer. El sincronizador no tiene la culpa.
- **Rotar el token:**
  1. Ejecutar `select public.comex_nuevo_token();` en el SQL Editor.
  2. Pegar el resultado en `TOKEN_SYNC`.
  3. **Nunca** compartirlo en chats, correos ni GitHub.

## 6. Reglas de cálculo (en `comercio_exterior.html`)

### Etapas (`ETAPAS`), en días calendario
| Etapa | Desde → Hasta |
|---|---|
| E1 Producción a entrega del proveedor | activación → entrega proveedor |
| E2 Entrega a zarpe | entrega proveedor → salida origen |
| E3 Tránsito internacional | salida → llegada a puerto |
| E4 Puerto a bodega | llegada a puerto → llegada a bodega |
| Total | activación → bodega |

### Estadísticas
- **Mediana:** el embarque típico.
- **Escenario lento:** el percentil `pct` (P90 por defecto). Se usa mediana y no promedio porque un embarque atípico dispara el promedio.
- **Referencia (`referenciaDe`):** es el grupo `tipo_operacion + vía` si tiene 3 o más finalizados. Si no, toda la vía; si tampoco alcanza, todos.
  - Los filtros de Proveedor y Factura **no** cambian la referencia (`pasaFiltros(e, {paraReferencia: true})`).
- **Parámetros (`PARAM_DEFECTO`):** `tol: 3`, `pct: 90`, rango válido `2025-09-01..2027-12-31`.
  - Se guardan por navegador en `localStorage`. El navegador del usuario tiene `tol = 1`.
  - Las fechas fuera de rango no entran en los cálculos y aparecen en Calidad de datos.

### Activas (`analizarActiva`)
- **Días en etapa:** desde el último hito cumplido hasta hoy. Una fecha cuenta como cumplida si es de hoy o anterior.
- **Desfase:** días en etapa − mediana.
- **Bodega proyectada:** inicio de la etapa actual + max(días que ya lleva, mediana) + medianas de las etapas que faltan.
- **Semáforo:**
  - 🔴 Atrasado: los días en la etapa superan el escenario lento, o la fecha estimada de bodega ya pasó.
  - 🟡 En riesgo: los días superan la mediana + tol, o la proyección queda más de `tol` días después de la fecha estimada.
  - 🟢 A tiempo: el resto.
- **Estado del proceso (`estadoProceso`):** es la primera tarea sin fecha después de la última tarea hecha.
  - Las tareas vacías anteriores se muestran como "Otras sin fecha".
  - Orden de las tareas (`TAREAS`), igual al de las columnas del Excel y **sin anticipo**, por decisión del usuario: activación, documentos, pago final, entrega proveedor, cotización, asignación, recogida, reserva, salida, llegada a puerto, liberación DIAN, impuestos, levante, salida transporte, bodega.
- **Última novedad (`ultimaNovedad`):** la última anotación con formato `Mes. día:` de Observaciones. El año se deduce.
  - Si no hay novedad hace más de 7 días (`DIAS_SIN_NOVEDAD`), sale una alerta.
  - La bitácora completa se abre en un `<dialog>`.
- **Tarjetas como filtro (`TARJETAS_ACTIVAS`, `filtroTarjeta`):** Atrasados, En riesgo, A tiempo y Fecha de bodega vencida son botones. Cada tarjeta tiene **una sola regla** que sirve para contar y para filtrar, así el número siempre coincide con las filas. El conteo se hace después de los demás filtros de la tabla. Segundo clic, "Embarques activos", "Ver todos" o 🧹 Limpiar filtros lo quitan. No se guarda al recargar. "Exportar Excel" lleva lo que se ve en la tabla; el gráfico de etapas, las alertas y el hallazgo no se filtran.

### Finalizadas (`pintarFinalizadas`)
- **Tarjetas, gráficos y resumen:** muestran mediana / lento / n por operación, vía y ruta.
- **Tabla de proveedores:** la E1 de cada proveedor comparada contra la mediana general de E1.
- **Detalle:** amarillo si pasa la mediana + tol; rojo si pasa el escenario lento.
  - **Tachado:** son días negativos por fechas al revés, y se excluyen de los cálculos.
  - **Desfase total:** total − mediana del total de su referencia.

### Cuadro de desfases (`desfases.html`)
- **Columnas:** solo las fechas que usan los desfases (`FECHAS`), con llaves alternativas porque las activas y el consolidado no tienen los mismos encabezados. Cotización, asignación, recogida, reserva, anticipo y pago de impuestos ya no se muestran aquí (siguen en el tablero).
- **Desfases (2026-12-18, definidos por el usuario):** `DESFASES_BASE`, en este orden: corrección de documentos (documentos corregidos − documentos), entrega proveedor (entrega proveedor − pago final), salida de origen (salida origen − entrega proveedor), tránsito internacional (llegada a puerto − salida origen), liberación DIAN (liberación DIAN − llegada a puerto), levante (levante − liberación DIAN), salida de puerto (salida transporte − levante), llegada a bodega (llegada a bodega − salida transporte). Más el ciclo total (bodega − activación) como referencia.
  - Cada desfase tiene sus dos fechas fijas; si una de las dos columnas no tiene datos en la vista, el desfase se oculta y se nombra en el hallazgo.
  - La suma de los 8 no es el ciclo total: ninguno mide activación → documentos ni documentos corregidos → pago final.
  - Liberación DIAN + levante reemplazan la columna "Proceso de aduana" (levante − llegada a puerto), que se quitó.
  - Todos llevan `sinNegativos`: un negativo se marca ⚠️ como dato a revisar y queda fuera de promedio y mediana (`revisar` cuenta cuántos).
  - El sync y el SQL no cambian: todas las fechas ya llegan en `crudo`.
  - Los encabezados se comparan por su esqueleto (`esqueleto()`: sin tildes, mayúsculas, signos ni "de/del/la/el/a/los/las"). Cuando comex unifique las columnas del consolidado de finalizadas, los 8 desfases aparecen solos. Nombres que lee: Fecha documentos, Fecha entrega documentos corregidos (o Fecha documentos corregidos), Fecha pago final, Fecha entrega proveedor, Fecha de salida origen (o Fecha de salida), Fecha de llegada a puerto, Fecha liberación DIAN, Fecha levante, Fecha salida transporte, Fecha estimada de llegada a la bodega (o Fecha llegada a bodega), Fecha activación importación (o Fecha activación).
- **Promedio y mediana:** salen con su n, y las fechas futuras no entran en ellos.
- **Vista guardada:** se guarda en `localStorage` con la clave `comex_desfases_vista_v1`.

## 7. Cómo probar
- **Servidor local:** `python3 -m http.server 8765` en la raíz del repo.
- **Pruebas con Playwright:** interceptan `supabase-js` con un mock que devuelve filas reales de `comex_embarques` y sesión falsa.
- **Antes de publicar, revisar:**
  - que no haya errores en consola;
  - que los filtros funcionen, incluido 🧹 Limpiar filtros;
  - que la bitácora se abra;
  - que el botón ⚡ funcione (con un mock de respuesta `ok` y otra de "muy seguido");
  - que `desfases.html` y `guia.html` abran en una pestaña nueva.

## 8. Seguridad
- **El repositorio es PÚBLICO.**
  - No subir capturas, nombres de proveedores, facturas ni datos comerciales.
  - La guía con capturas reales es un PDF fuera del repo (en los archivos del proyecto).
- **Llaves:**
  - La llave `sb_publishable_…` es pública por diseño.
  - **Nunca** subir una `service_role` ni el `TOKEN_SYNC`.
- **El login aparte NO es control de acceso.** Cualquier usuario autenticado de Supabase (de cualquier área) puede leer `comex_embarques`.
- **HTML seguro:** todo lo que entra a `innerHTML` pasa por `esc()`.

## 9. Pendientes
1. **Control de acceso real por área:** RLS por usuario/área. Está esperando que el usuario responda:
   - cuáles son los correos del equipo de comex;
   - si el administrador ve ambas áreas;
   - si la restricción aplica en los dos sentidos.
2. **Cuenta del Apps Script:** el script corre en una cuenta personal. Conviene moverlo a una cuenta compartida del área.
3. **Calidad del informe:**
   - normalizar los nombres de proveedor (hay duplicados como "Co., Ltd" y "Co., Ltd.");
   - agregar al consolidado las columnas que le faltan, con los mismos encabezados de las activas: Fecha entrega documentos corregidos, Fecha liberación DIAN, Fecha levante, Fecha salida transporte (la página ya las reconoce);
   - corregir las fechas al revés y los tránsitos de 0 días.
4. **Hallazgos de la validación (2026-12-18), abiertos:**
   - la bodega proyectada sale optimista: sumar medianas de etapas no da la mediana del total;
   - el lead time típico de finalizadas mezcla modos y tipos (exportación aérea vs. importación marítima); conviene segmentarlo;
   - un P90 con muy pocos embarques (ej. 5 en importación aérea) no es confiable;
   - no hay historia: la sincronización reemplaza todo y no hay clave por embarque, así que no se mide cumplimiento contra la fecha comprometida.
5. **Preguntas abiertas al usuario:**
   - ¿las fechas de abril y mayo de 2025 son embarques reales o errores de digitación?
   - ¿comex puede agregar un ID único por embarque, o asegurar que el No. Impo siempre esté lleno?
   - en despachos parciales, ¿cada despacho es un embarque o se mide la factura completa?

## 10. Publicación
- **Se trabaja en la rama `comercio-exterior-lead-time`.**
- **Pasar a `main` solo con autorización explícita del usuario.** Después se hace un fast-forward de `main` (`git merge --ff-only`).
- **El SQL nuevo va en `/sql`**, numerado y siempre idempotente.
