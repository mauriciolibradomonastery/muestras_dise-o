-- =====================================================================
-- 30 · Tarjeta "Indicadores de Gestión" (enlace externo de edición)
-- ---------------------------------------------------------------------
-- Correr ANTES de publicar menu.html. Solo agrega; no cambia datos.
-- El enlace permite EDITAR a quien lo tenga: va solo en la base, nunca
-- en el repo (es público). La web lo recibe únicamente con permiso.
-- =====================================================================
begin;
alter table public.accesos_panel drop constraint if exists accesos_panel_modulo_check;
alter table public.accesos_panel add constraint accesos_panel_modulo_check
    check (modulo in ('departamento_tecnico', 'auditorias_nacionales', 'comercio_exterior',
                      'garantias', 'indicadores_gestion'));

create table if not exists public.enlaces_panel (
    modulo     text primary key,
    url        text not null check (url like 'https://%'),
    para_todos boolean not null default false,  -- true: cualquier usuario con sesión
    creado_en  timestamptz not null default now()
);
alter table public.enlaces_panel enable row level security;
revoke all on public.enlaces_panel from public, anon, authenticated;
grant select on public.enlaces_panel to authenticated;

drop policy if exists enlaces_panel_ver on public.enlaces_panel;
create policy enlaces_panel_ver on public.enlaces_panel for select to authenticated
    using (para_todos or public.puede_ver_modulo(modulo));
commit;

-- Enlace:     insert into public.enlaces_panel (modulo, url) values ('indicadores_gestion', '<enlace>')
--             on conflict (modulo) do update set url = excluded.url;
-- Verificar:  select modulo, para_todos from public.enlaces_panel;
-- Volver atrás: drop table public.enlaces_panel;
