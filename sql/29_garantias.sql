-- =====================================================================
-- 29 · GARANTÍAS EN EL PANEL (solo consulta)  ·  Monastery
-- ---------------------------------------------------------------------
-- QUÉ HACE
--   1. garantias_registros: copia diaria de los Excel de garantías. Se
--      reemplaza completa en cada carga. NO guarda nombres de clientes,
--      números de pedido ni observaciones.
--   2. garantias_cargas: bitácora (sello "datos al ...", errores de lectura).
--   3. garantias_cargar(token, filas, archivos): única puerta de entrada.
--      Todo o nada, y rechaza una carga vacía o mucho más pequeña que la
--      anterior (señal de un Excel dañado o a medio guardar).
--   4. Módulo 'garantias' en accesos_panel.
--
-- PERMISOS: lee solo quien tenga el módulo autorizado (RLS, no solo la
-- tarjeta). Nadie escribe desde la web. Del token se guarda solo la huella.
-- Idempotente. No toca ninguna tabla existente, salvo el check de accesos_panel.
-- =====================================================================
begin;

alter table public.accesos_panel drop constraint if exists accesos_panel_modulo_check;
alter table public.accesos_panel add constraint accesos_panel_modulo_check
    check (modulo in ('departamento_tecnico', 'auditorias_nacionales', 'comercio_exterior', 'garantias'));

create table if not exists public.garantias_registros (
    id            bigint generated always as identity primary key,
    archivo       text not null,
    fila          integer not null,                 -- fila del Excel, para ubicarla rápido
    fecha         date,                             -- revisión de calidad; si falta, respuesta
    origen_fecha  text not null check (origen_fecha in ('REVISIÓN', 'RESPUESTA (RESPALDO)', 'SIN FECHA')),
    tipo_registro text not null check (tipo_registro in ('CALIDAD', 'CAMBIO')),
    clasificacion text not null,
    estado        text,
    cantidad      integer,
    proveedor     text,
    coleccion     text,
    referencia    text,
    linea         text,
    color         text,
    errores       text                              -- columnas con valores ilegibles
);
comment on table public.garantias_registros is
    'Copia diaria de los Excel de garantías. Se reemplaza completa en cada carga; no editar aquí.';

create table if not exists public.garantias_cargas (
    id        bigint generated always as identity primary key,
    filas     integer not null,
    archivos  jsonb not null default '[]'::jsonb,   -- [{archivo, filas}]
    creado_en timestamptz not null default now()
);

-- Sin políticas: invisible para la web
create table if not exists public.garantias_config (
    clave          text primary key,
    valor          text not null,
    actualizado_en timestamptz not null default now()
);

alter table public.garantias_registros enable row level security;
alter table public.garantias_cargas    enable row level security;
alter table public.garantias_config    enable row level security;
revoke all on public.garantias_registros, public.garantias_cargas, public.garantias_config
    from public, anon, authenticated;
grant select on public.garantias_registros, public.garantias_cargas to authenticated;

drop policy if exists garantias_registros_leer on public.garantias_registros;
create policy garantias_registros_leer on public.garantias_registros
    for select to authenticated using ((select public.puede_ver_modulo('garantias')));
drop policy if exists garantias_cargas_leer on public.garantias_cargas;
create policy garantias_cargas_leer on public.garantias_cargas
    for select to authenticated using ((select public.puede_ver_modulo('garantias')));

create or replace function public.garantias_cargar(p_token text, p_filas jsonb, p_archivos jsonb default '[]'::jsonb)
returns integer
language plpgsql security definer
set search_path to ''
as $$
declare
    huella text;
    nuevas integer;
    previas integer;
begin
    select valor into huella from public.garantias_config where clave = 'token_sha256';
    if huella is null or p_token is null or length(p_token) < 32
       or encode(extensions.digest(p_token, 'sha256'), 'hex') <> huella then
        raise exception 'Token de carga inválido' using errcode = '28000';
    end if;

    perform pg_advisory_xact_lock(hashtext('garantias_cargar'));
    nuevas := case when jsonb_typeof(p_filas) = 'array' then jsonb_array_length(p_filas) else 0 end;
    select count(*) into previas from public.garantias_registros;
    if nuevas = 0 or nuevas < previas * 0.8 then
        raise exception 'Carga rechazada: % filas nuevas frente a % actuales', nuevas, previas using errcode = '22023';
    end if;

    delete from public.garantias_registros where id > 0;
    insert into public.garantias_registros
        (archivo, fila, fecha, origen_fecha, tipo_registro, clasificacion, estado, cantidad,
         proveedor, coleccion, referencia, linea, color, errores)
    select f.archivo, f.fila, f.fecha, f.origen_fecha, f.tipo_registro, f.clasificacion, f.estado, f.cantidad,
           f.proveedor, f.coleccion, f.referencia, f.linea, f.color, f.errores
    from jsonb_to_recordset(p_filas) as f(
        archivo text, fila integer, fecha date, origen_fecha text, tipo_registro text, clasificacion text,
        estado text, cantidad integer, proveedor text, coleccion text, referencia text, linea text,
        color text, errores text);

    insert into public.garantias_cargas (filas, archivos) values (nuevas, coalesce(p_archivos, '[]'::jsonb));
    return nuevas;
end; $$;
revoke all on function public.garantias_cargar(text, jsonb, jsonb) from public;
grant execute on function public.garantias_cargar(text, jsonb, jsonb) to anon, authenticated;

commit;

-- Registrar el token (el equipo que carga lo crea y muestra solo su huella SHA-256):
--   insert into public.garantias_config (clave, valor) values ('token_sha256', '<huella>')
--   on conflict (clave) do update set valor = excluded.valor, actualizado_en = now();
-- Si una baja grande de filas es real:  delete from public.garantias_registros;  y volver a cargar.
-- Verificar:  select * from public.garantias_cargas order by id desc limit 5;
-- Volver atrás: drop function public.garantias_cargar(text, jsonb, jsonb);
--               drop table public.garantias_registros, public.garantias_cargas, public.garantias_config;
