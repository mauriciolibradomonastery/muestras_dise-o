-- =====================================================================
-- 31 · % DISTRIBUIDORES / % VENTA DIRECTA EN LA PRE-ORDEN  ·  Monastery
-- ---------------------------------------------------------------------
-- QUÉ HACE
--   Agrega preordenes.pct_distribuidores (0.3 = 30 %). Vacío = no se ha definido.
-- POR QUÉ UNA SOLA COLUMNA
--   % Venta directa es siempre 100 − distribuidores. Si se guardaran los dos, algún día podrían no sumar 100.
-- EL VALOR O.C CON IVA NO SE GUARDA: sale de valores que ya están congelados en la fila
--   (cantidad y precio en referencias, tasa de IVA en simuladores → parametros.params.iva).
-- NO CAMBIA datos existentes ni el trigger. Idempotente. Ejecutar ANTES de publicar preorden.html.
-- =====================================================================
begin;

alter table public.preordenes add column if not exists pct_distribuidores numeric;

alter table public.preordenes drop constraint if exists preordenes_pct_distribuidores_rango;
alter table public.preordenes add constraint preordenes_pct_distribuidores_rango
    check (pct_distribuidores between 0 and 1);

comment on column public.preordenes.pct_distribuidores is
    'Proporción para distribuidores (0.3 = 30 %). Venta directa = 1 − este valor. Null = sin definir. sql/31';

commit;

-- VERIFICACIÓN (solo lectura). Esperado: columna = 1, regla = 1.
select (select count(*) from information_schema.columns
         where table_schema = 'public' and table_name = 'preordenes' and column_name = 'pct_distribuidores') as columna,
       (select count(*) from pg_constraint where conname = 'preordenes_pct_distribuidores_rango')            as regla;

-- VOLVER ATRÁS (publicar antes la versión anterior de preorden.html; se pierden los porcentajes guardados):
--   alter table public.preordenes drop column if exists pct_distribuidores;
