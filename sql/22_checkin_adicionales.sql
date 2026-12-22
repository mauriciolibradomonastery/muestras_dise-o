-- =====================================================================
-- 22 · ADICIONALES EN EL CHECK-IN DE TABILITY  ·  Monastery
-- ---------------------------------------------------------------------
-- POR QUÉ
--   v_checkin_tability une `coleccion` con el catálogo `colecciones` por nombre exacto. Al marcar filas
--   como "INVICTUS ADICIONAL" dejaron de coincidir con "Q4-INVICTUS", quedaron sin año y salieron del check-in.
-- QUÉ HACE
--   Solo en las filas cuya colección trae la palabra "adicional(es)", quita esa palabra y busca el resto
--   en colecciones.coleccion o colecciones.nombre_en_excel. Las demás filas se cruzan igual que antes.
--   Si un adicional no encuentra su colección, conserva su nombre (sin año), como hasta ahora.
-- NO TOCA la tabla produccion ni el informe "Adicionales" de la página.
-- security_invoker=true se repite a propósito: sin él, la vista se saltaría las políticas RLS.
-- Idempotente. Ejecutar completo en Supabase → SQL Editor.
-- =====================================================================
create or replace view public.v_checkin_tability with (security_invoker = true) as
with p as (
    select pr.coleccion, pr.origen, pr.unidades_preventa, pr.fecha_real_bodega, pr.sincronizado_en,
           case when pr.coleccion ~* '\madicional(es)?\M'
                then upper(btrim(regexp_replace(
                         regexp_replace(pr.coleccion, '\madicional(es)?\M', '', 'gi'), '\s+', ' ', 'g')))
           end as base
      from public.produccion pr
)
select coalesce(c.coleccion, p.coleccion) as coleccion,
       c.anio,
       c.orden,
       p.origen,
       coalesce(sum(p.unidades_preventa), 0)::integer as preventa,
       coalesce(sum(p.unidades_preventa) filter (where p.fecha_real_bodega is not null), 0)::integer as ingresadas,
       coalesce(sum(p.unidades_preventa) filter (where p.fecha_real_bodega is null), 0)::integer as pendientes,
       max(p.sincronizado_en) as sincronizado_en
  from p
  left join public.colecciones c
    on (p.base is null and c.coleccion = p.coleccion)
    or (p.base is not null and p.base in (upper(c.coleccion), upper(c.nombre_en_excel)))
 group by coalesce(c.coleccion, p.coleccion), c.anio, c.orden, p.origen;

-- VERIFICACIÓN: no debe salir ninguna colección con "ADICIONAL" y los dos totales deben ser iguales.
select (select count(*) from public.v_checkin_tability where coleccion ilike '%adicional%') as adicionales_sueltos,
       (select sum(preventa) from public.v_checkin_tability) as total_vista,
       (select round(sum(unidades_preventa)) from public.produccion) as total_tabla;

-- VUELTA ATRÁS (definición anterior):
-- create or replace view public.v_checkin_tability with (security_invoker = true) as
-- select p.coleccion, c.anio, c.orden, p.origen,
--        coalesce(sum(p.unidades_preventa), 0)::integer as preventa,
--        coalesce(sum(p.unidades_preventa) filter (where p.fecha_real_bodega is not null), 0)::integer as ingresadas,
--        coalesce(sum(p.unidades_preventa) filter (where p.fecha_real_bodega is null), 0)::integer as pendientes,
--        max(p.sincronizado_en) as sincronizado_en
--   from public.produccion p left join public.colecciones c on c.coleccion = p.coleccion
--  group by p.coleccion, c.anio, c.orden, p.origen;
