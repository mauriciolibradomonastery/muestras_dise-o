-- =====================================================================
-- 25 · LISTAS DE DESARROLLADOR Y COLECCIÓN EN LA PRE-ORDEN  ·  Monastery
-- ---------------------------------------------------------------------
-- POR QUÉ
--   Escribir a mano estos campos deja el mismo dato de varias formas ("A. Pérez", "ANA PEREZ") y
--   después no se puede buscar ni agrupar. La lista ofrece los valores conocidos, pero NO obliga: el campo
--   de la pre-orden sigue siendo texto libre (pedido 2026-12-23), por eso no hay llave foránea.
-- POR QUÉ UNA TABLA Y NO UNA LISTA EN EL HTML
--   Se agregan o quitan valores desde la página, sin publicar código. Además el repositorio es público:
--   los nombres de las personas viven solo en la base (por eso este script tampoco los trae).
-- PERMISOS
--   Leer y agregar: cualquier usuario con sesión. Quitar: quien lo agregó o un editor de costeo.
--   Quitar un valor de la lista no cambia las pre-órdenes que ya lo usan.
-- Idempotente. Requiere el script 19 (es_editor_costeo). Ejecutar ANTES de publicar la página.
-- =====================================================================
begin;

create table if not exists public.preorden_opciones (
    id          bigint generated always as identity primary key,
    campo       text        not null check (campo in ('desarrollador', 'coleccion')),
    valor       text        not null check (valor <> '' and length(valor) <= 120),
    creado_por  text,
    creado_en   timestamptz not null default now()
);
-- El mismo valor en mayúsculas o minúsculas cuenta como repetido
create unique index if not exists preorden_opciones_unica on public.preorden_opciones (campo, upper(valor));

create or replace function public.preorden_opcion_sellar()
returns trigger language plpgsql set search_path to '' as $$
begin
    new.valor      := btrim(regexp_replace(new.valor, '\s+', ' ', 'g'));
    new.creado_por := lower(coalesce(auth.jwt() ->> 'email', 'supabase (panel)'));
    new.creado_en  := now();
    return new;
end; $$;

drop trigger if exists trg_preorden_opciones_sello on public.preorden_opciones;
create trigger trg_preorden_opciones_sello
    before insert on public.preorden_opciones
    for each row execute function public.preorden_opcion_sellar();

alter table public.preorden_opciones enable row level security;

drop policy if exists "leer" on public.preorden_opciones;
create policy "leer" on public.preorden_opciones
    for select to authenticated using (true);

drop policy if exists "agregar" on public.preorden_opciones;
create policy "agregar" on public.preorden_opciones
    for insert to authenticated with check (true);   -- el autor lo fija el trigger

drop policy if exists "quitar autor o editor" on public.preorden_opciones;
create policy "quitar autor o editor" on public.preorden_opciones
    for delete to authenticated
    using (creado_por = lower(coalesce(auth.jwt() ->> 'email', '')) or public.es_editor_costeo());

-- Sin UPDATE a propósito: corregir un valor es quitarlo y agregarlo de nuevo
revoke all on public.preorden_opciones from anon, authenticated;
grant select, insert, delete on public.preorden_opciones to authenticated;

commit;

-- CARGA INICIAL (se ejecuta en el SQL Editor, sin guardar los nombres en este archivo):
--   insert into public.preorden_opciones (campo, valor) values ('desarrollador', '…'), ('coleccion', '…')
--   on conflict do nothing;

-- VERIFICACIÓN (solo lectura). Esperado: rls = true, politicas = 3, anon = false, puede_cambiar = false.
select (select relrowsecurity from pg_class where oid = 'public.preorden_opciones'::regclass)                    as rls,
       (select count(*) from pg_policies where schemaname = 'public' and tablename = 'preorden_opciones')        as politicas,
       has_table_privilege('anon', 'public.preorden_opciones', 'select')                                         as anon,
       has_table_privilege('authenticated', 'public.preorden_opciones', 'update')                                as puede_cambiar;

-- VOLVER ATRÁS (publicar antes la versión anterior de preorden.html):
--   drop table if exists public.preorden_opciones;
--   drop function if exists public.preorden_opcion_sellar();
