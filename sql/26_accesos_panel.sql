-- =====================================================================
-- 26 · Accesos del panel por correo (visor de solo consulta)
-- ---------------------------------------------------------------------
-- Solo AGREGA una tabla y una función. No toca dpto_tecnico, auditorías
-- ni ninguna política existente: quienes trabajan hoy no notan cambios.
-- Los correos van solo en la base, nunca en el repo (es público).
-- =====================================================================
begin;

create table if not exists public.accesos_panel (
    modulo    text not null check (modulo in ('departamento_tecnico')),
    email     text not null check (email = lower(btrim(email)) and email like '%_@_%'),
    creado_en timestamptz not null default now(),
    primary key (modulo, email)
);
comment on table public.accesos_panel is
    'Correos autorizados por módulo del panel. Sin políticas: la web no puede leerla; se administra desde Supabase.';

alter table public.accesos_panel enable row level security;
revoke all on public.accesos_panel from public, anon, authenticated;

-- Responde solo sí o no para quien pregunta; no revela la lista.
create or replace function public.puede_ver_modulo(p_modulo text)
returns boolean
language sql stable security definer
set search_path to ''
as $$
    select exists (
        select 1 from public.accesos_panel a
        where a.modulo = p_modulo
          and a.email = lower(coalesce(auth.jwt() ->> 'email', ''))
    );
$$;
revoke all on function public.puede_ver_modulo(text) from public, anon;
grant execute on function public.puede_ver_modulo(text) to authenticated;

commit;

-- Autorizar:  insert into public.accesos_panel (modulo, email)
--             values ('departamento_tecnico', lower('correo@ejemplo.com')) on conflict do nothing;
-- Quitar:     delete from public.accesos_panel where modulo = 'departamento_tecnico' and email = 'correo@ejemplo.com';
-- Verificar:  select modulo, email from public.accesos_panel order by 1, 2;
-- Volver atrás: drop function public.puede_ver_modulo(text); drop table public.accesos_panel;
