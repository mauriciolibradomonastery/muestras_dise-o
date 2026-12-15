-- =====================================================================
-- 19 · SIMULADOR DE COSTOS (simulaciones guardadas, rangos de PVP y fotos)  ·  Monastery
-- ---------------------------------------------------------------------
-- QUÉ HACE
--   1. Tabla sim_rangos_pvp: rango de PVP (mínimo, máximo y sugerido) por
--      sublínea + género. El simulador llena el PVP solo con el sugerido y avisa
--      si el PVP digitado queda fuera del rango.
--   2. Tabla sim_simulaciones: las simulaciones que el usuario decide GUARDAR,
--      con nombre de referencia, fecha, foto y una "foto" (copia) de los
--      parámetros con que se calcularon.
--   3. Bucket de Storage "simulador-fotos" para la imagen de cada simulación.
--
-- POR QUÉ SE GUARDA UNA COPIA DE LOS PARÁMETROS
--   Si mañana cambia el % de nacionalización de China, una simulación de hoy
--   NO debe cambiar sola: debe mostrar lo que se calculó ese día, igual que un
--   Excel impreso. La página puede ofrecer "recalcular con parámetros actuales",
--   pero eso es una decisión del usuario, nunca automática.
--
-- DE DÓNDE SALEN LOS PARÁMETROS (no se crean tablas nuevas para eso)
--   prod_parametros · prod_nacionalizacion · wip_margenes_minimos
--   (las mismas que usa produccion.html; decidido 2026-12-15).
--
-- PERMISOS
--   · sim_rangos_pvp: todos los usuarios con sesión LEEN; solo editores de
--     costeo (es_editor_costeo()) crean/cambian/borran. Queda sellado quién y cuándo.
--   · sim_simulaciones: todos los usuarios con sesión LEEN y GUARDAN.
--     Cambiar o borrar: quien la creó o un editor de costeo.
--     creado_por lo pone la base (no la página), así nadie puede firmar por otro.
--   · Bucket: igual que los demás (lectura pública por enlace, ver §10 3.2);
--     solo usuarios con sesión suben; nadie modifica ni borra desde la web.
--
-- Idempotente. Ejecutar completo en Supabase → SQL Editor.
-- =====================================================================

begin;

-- ---------------------------------------------------------------------
-- 1. Rangos de PVP por sublínea + género
-- ---------------------------------------------------------------------
create table if not exists public.sim_rangos_pvp (
    sublinea         text        not null,
    genero           text        not null default '',   -- '' = aplica a cualquier género (igual que wip_margenes_minimos)
    pvp_min          numeric(14,2),
    pvp_max          numeric(14,2),
    pvp_sugerido     numeric(14,2),
    actualizado_en   timestamptz not null default now(),
    actualizado_por  text,
    primary key (sublinea, genero),
    constraint sim_rangos_pvp_positivos check (
        coalesce(pvp_min, 0) >= 0 and coalesce(pvp_max, 0) >= 0 and coalesce(pvp_sugerido, 0) >= 0
    ),
    constraint sim_rangos_pvp_orden check (
        pvp_min is null or pvp_max is null or pvp_min <= pvp_max
    ),
    constraint sim_rangos_pvp_sugerido_en_rango check (
        pvp_sugerido is null
        or ((pvp_min is null or pvp_sugerido >= pvp_min) and (pvp_max is null or pvp_sugerido <= pvp_max))
    )
);

-- Claves siempre en MAYÚSCULAS y sin espacios sobrantes ("pant " = "PANT").
create or replace function public.sim_normalizar_rango()
returns trigger language plpgsql set search_path to '' as $$
begin
    new.sublinea := upper(btrim(new.sublinea));
    new.genero   := upper(btrim(coalesce(new.genero, '')));
    if new.sublinea = '' then
        raise exception 'La sublínea no puede quedar vacía.';
    end if;
    return new;
end; $$;

drop trigger if exists trg_sim_rangos_normalizar on public.sim_rangos_pvp;
create trigger trg_sim_rangos_normalizar
    before insert or update on public.sim_rangos_pvp
    for each row execute function public.sim_normalizar_rango();

-- Sello de quién/cuándo (función que ya usan las tablas de costeo).
drop trigger if exists trg_sim_rangos_sello on public.sim_rangos_pvp;
create trigger trg_sim_rangos_sello
    before insert or update on public.sim_rangos_pvp
    for each row execute function public.sellar_cambio_costeo();

alter table public.sim_rangos_pvp enable row level security;

drop policy if exists "leer" on public.sim_rangos_pvp;
create policy "leer" on public.sim_rangos_pvp
    for select to authenticated using (true);

drop policy if exists "editar solo editores" on public.sim_rangos_pvp;
create policy "editar solo editores" on public.sim_rangos_pvp
    for all to authenticated
    using (public.es_editor_costeo())
    with check (public.es_editor_costeo());

revoke all on public.sim_rangos_pvp from anon;
grant select, insert, update, delete on public.sim_rangos_pvp to authenticated;

-- ---------------------------------------------------------------------
-- 2. Simulaciones guardadas
-- ---------------------------------------------------------------------
create table if not exists public.sim_simulaciones (
    id                bigint generated always as identity primary key,
    nombre_referencia text        not null,
    pais              text,
    linea             text,
    sublinea          text,
    genero            text,
    margen            numeric,        -- margen Monastery calculado (0.87 = 87 %)
    margen_minimo     numeric,
    entradas          jsonb       not null,   -- lo que digitó el usuario
    parametros        jsonb       not null,   -- copia de los parámetros usados ese día
    resultados        jsonb       not null,   -- todas las líneas calculadas
    foto_url          text,
    creado_por        text,
    creado_en         timestamptz not null default now(),
    actualizado_en    timestamptz not null default now(),
    constraint sim_nombre_no_vacio check (btrim(nombre_referencia) <> ''),
    constraint sim_foto_https check (foto_url is null or foto_url like 'https://%')
);

create index if not exists sim_simulaciones_creado_en_idx on public.sim_simulaciones (creado_en desc);

-- Quién y cuándo lo pone la BASE: la página no puede falsificarlo.
create or replace function public.sim_sellar_simulacion()
returns trigger language plpgsql set search_path to '' as $$
begin
    new.nombre_referencia := btrim(new.nombre_referencia);
    if tg_op = 'INSERT' then
        new.creado_por := lower(coalesce(auth.jwt() ->> 'email', 'supabase (panel)'));
        new.creado_en  := now();
    else
        new.creado_por := old.creado_por;   -- no se puede cambiar el autor
        new.creado_en  := old.creado_en;    -- ni la fecha de creación
    end if;
    new.actualizado_en := now();
    return new;
end; $$;

drop trigger if exists trg_sim_simulaciones_sello on public.sim_simulaciones;
create trigger trg_sim_simulaciones_sello
    before insert or update on public.sim_simulaciones
    for each row execute function public.sim_sellar_simulacion();

alter table public.sim_simulaciones enable row level security;

drop policy if exists "leer" on public.sim_simulaciones;
create policy "leer" on public.sim_simulaciones
    for select to authenticated using (true);

drop policy if exists "guardar" on public.sim_simulaciones;
create policy "guardar" on public.sim_simulaciones
    for insert to authenticated with check (true);   -- el autor lo fija el trigger

drop policy if exists "cambiar autor o editor" on public.sim_simulaciones;
create policy "cambiar autor o editor" on public.sim_simulaciones
    for update to authenticated
    using (creado_por = lower(coalesce(auth.jwt() ->> 'email', '')) or public.es_editor_costeo())
    with check (creado_por = lower(coalesce(auth.jwt() ->> 'email', '')) or public.es_editor_costeo());

drop policy if exists "borrar autor o editor" on public.sim_simulaciones;
create policy "borrar autor o editor" on public.sim_simulaciones
    for delete to authenticated
    using (creado_por = lower(coalesce(auth.jwt() ->> 'email', '')) or public.es_editor_costeo());

revoke all on public.sim_simulaciones from anon;
grant select, insert, update, delete on public.sim_simulaciones to authenticated;

-- ---------------------------------------------------------------------
-- 3. Bucket de fotos del simulador (misma configuración que inventario-fotos)
-- ---------------------------------------------------------------------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('simulador-fotos', 'simulador-fotos', true, 2097152, array['image/jpeg', 'image/png', 'image/webp'])
on conflict (id) do update
   set public = excluded.public,
       file_size_limit = excluded.file_size_limit,
       allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists "simulador subir fotos" on storage.objects;
create policy "simulador subir fotos"
    on storage.objects for insert to authenticated
    with check (bucket_id = 'simulador-fotos');

drop policy if exists "simulador leer fotos" on storage.objects;
create policy "simulador leer fotos"
    on storage.objects for select to authenticated
    using (bucket_id = 'simulador-fotos');

commit;

-- ---------------------------------------------------------------------
-- VERIFICACIÓN (solo lectura). Esperado: 2 tablas con RLS = true,
-- 2 políticas en rangos, 4 en simulaciones, 1 bucket, 2 políticas de storage.
-- ---------------------------------------------------------------------
select 'tabla' as tipo, c.relname as nombre, c.relrowsecurity::text as detalle
  from pg_class c join pg_namespace n on n.oid = c.relnamespace
 where n.nspname = 'public' and c.relname in ('sim_rangos_pvp', 'sim_simulaciones')
union all
select 'politica', tablename || ' · ' || policyname, cmd
  from pg_policies
 where (schemaname = 'public' and tablename in ('sim_rangos_pvp', 'sim_simulaciones'))
    or (schemaname = 'storage' and policyname like 'simulador %')
union all
select 'bucket', id, public::text from storage.buckets where id = 'simulador-fotos'
order by 1, 2;

-- ---------------------------------------------------------------------
-- VOLVER ATRÁS (solo si todavía no hay simulaciones ni fotos que conservar)
--   drop table if exists public.sim_simulaciones;
--   drop table if exists public.sim_rangos_pvp;
--   drop function if exists public.sim_sellar_simulacion();
--   drop function if exists public.sim_normalizar_rango();
--   drop policy if exists "simulador subir fotos" on storage.objects;
--   drop policy if exists "simulador leer fotos" on storage.objects;
--   delete from storage.buckets where id = 'simulador-fotos';   -- falla si tiene archivos
-- =====================================================================
