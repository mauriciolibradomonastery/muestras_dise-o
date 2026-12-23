-- =====================================================================
-- 28 · Comercio Exterior en el panel, solo para correos autorizados
-- ---------------------------------------------------------------------
-- Amplía los módulos de accesos_panel (scripts 26 y 27). No toca comex_*.
-- Los correos se agregan directo en la base, nunca aquí (repo público).
-- =====================================================================
begin;
alter table public.accesos_panel drop constraint if exists accesos_panel_modulo_check;
alter table public.accesos_panel add constraint accesos_panel_modulo_check
    check (modulo in ('departamento_tecnico', 'auditorias_nacionales', 'comercio_exterior'));
commit;

-- Verificar:  select modulo, count(*) from public.accesos_panel group by modulo;
