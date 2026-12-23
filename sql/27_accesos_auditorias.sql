-- =====================================================================
-- 27 · Auditorías Nacionales del panel, solo para correos autorizados
-- ---------------------------------------------------------------------
-- Amplía los módulos de accesos_panel (script 26). No toca auditorías.
-- Los correos se agregan directo en la base, nunca aquí (repo público).
-- =====================================================================
begin;
alter table public.accesos_panel drop constraint if exists accesos_panel_modulo_check;
alter table public.accesos_panel add constraint accesos_panel_modulo_check
    check (modulo in ('departamento_tecnico', 'auditorias_nacionales'));
commit;

-- Verificar:  select modulo, count(*) from public.accesos_panel group by modulo;
-- Volver atrás: borrar las filas de 'auditorias_nacionales' y repetir el check solo con 'departamento_tecnico'.
