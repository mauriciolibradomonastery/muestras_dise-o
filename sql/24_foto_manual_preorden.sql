-- =====================================================================
-- 24 · FOTO AÑADIDA A MANO EN LA PRE-ORDEN  ·  Monastery
-- ---------------------------------------------------------------------
-- POR QUÉ
--   Algunas simulaciones se guardan sin imagen. La página preorden.html deja añadirla en la pre-orden
--   solo en esos casos; si la simulación tiene imagen, se sigue usando la del simulador.
-- QUÉ HACE
--   Agrega preordenes.fotos_manuales: { "<id de la simulación>": ["https://…", …] }. Se guarda por
--   simulación porque una pre-orden puede tener varias y cada foto debe quedar con su referencia.
--   (La columna `fotos` del script 23 es una lista sin dueño: no sirve para eso y sigue sin uso.)
-- LOS ARCHIVOS van al bucket "simulador-fotos" (sql/19), con el prefijo PREORDEN_. No hay políticas nuevas:
--   la columna hereda las de la tabla (cambiar: autor o editor de costeo).
-- NO CAMBIA datos existentes ni el trigger. Idempotente. Ejecutar ANTES de publicar la página.
-- =====================================================================
begin;

alter table public.preordenes add column if not exists fotos_manuales jsonb not null default '{}';

alter table public.preordenes drop constraint if exists preordenes_fotos_manuales_validas;
alter table public.preordenes add constraint preordenes_fotos_manuales_validas check (
    jsonb_typeof(fotos_manuales) = 'object'
    -- Cada valor es una lista de 1 a 3 enlaces https (nunca base64: infla la tabla, ver sql/17)
    and not jsonb_path_exists(fotos_manuales, 'strict $.* ? (@.type() != "array")', '{}', true)
    and not jsonb_path_exists(fotos_manuales, 'strict $.* ? (@.size() < 1 || @.size() > 3)', '{}', true)
    and not jsonb_path_exists(fotos_manuales, '$.*[*] ? (@.type() != "string")')
    and not jsonb_path_exists(fotos_manuales, '$.*[*] ? (!(@ like_regex "^https://"))')
);

comment on column public.preordenes.fotos_manuales is
    'Fotos añadidas a mano por simulación sin imagen: {"<sim_id>": ["https://..."]}. Máx. 3 por simulación. sql/24';

commit;

-- VERIFICACIÓN (solo lectura). Esperado: columna = 1, regla = 1.
select (select count(*) from information_schema.columns
         where table_schema = 'public' and table_name = 'preordenes' and column_name = 'fotos_manuales') as columna,
       (select count(*) from pg_constraint where conname = 'preordenes_fotos_manuales_validas')            as regla;

-- VOLVER ATRÁS (publicar antes la versión anterior de preorden.html; se pierden los enlaces, no los archivos):
--   alter table public.preordenes drop column if exists fotos_manuales;
