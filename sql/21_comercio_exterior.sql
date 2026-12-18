-- =====================================================================
-- 21 · COMERCIO EXTERIOR: EMBARQUES Y LEAD TIME  ·  Monastery
-- ---------------------------------------------------------------------
-- QUÉ HACE
--   1. Crea comex_embarques: una fila por embarque del "Informe de
--      Importaciones & Exportaciones" (Google Drive).
--        estado = 'activa'      → pestañas en curso: Importaciones, CI Blu,
--                                 Exportaciones EE.UU., Exportaciones Mexico, Exportaciones Aruba
--        estado = 'finalizada'  → pestaña Consolidado finalizado (consolida las 5 anteriores)
--      tipo_operacion: Importación = llega a Colombia (Importaciones; CI Blu = se paga al
--      proveedor por medio de un tercero) · Exportación = viaja del origen (China, Perú...)
--      a Estados Unidos, México o Aruba. destino se deduce de la pestaña.
--   2. Lee las fechas tal como las escriben las personas ("25-sep-26",
--      "31-12-26", "PENDIENTE", "No Aplica") con comex_fecha(). Lo que no se
--      entiende NO se inventa: queda en NULL y se anota en la columna errores,
--      para que la página lo muestre en "Calidad de datos".
--   3. comex_reemplazar(estado, filas): reemplaza TODOS los embarques de un
--      estado en UNA sola transacción (o todo o nada). Así una sincronización
--      que falle a mitad de camino nunca deja la tabla a medias.
--   4. comex_cargar(token, estado, filas): puerta de entrada para el
--      sincronizador de Google Apps Script. Solo funciona con el token secreto
--      (se guarda únicamente su huella SHA-256, nunca el token).
--   5. comex_nuevo_token(): genera un token nuevo (anula el anterior) y lo
--      muestra UNA sola vez. Solo se puede ejecutar desde el SQL Editor.
--
-- POR QUÉ ASÍ
--   · El informe lo edita otra área en Drive: este sistema SOLO LEE el archivo.
--   · La página no lee Drive directamente: publicar la hoja en la web dejaría
--     los datos comerciales abiertos a cualquiera con el enlace. Aquí quedan
--     detrás del inicio de sesión (RLS: solo `authenticated` puede leer).
--   · Se guarda el texto original de cada celda (columna crudo) para poder
--     auditar cualquier cifra contra el archivo.
--
-- PERMISOS: usuarios con sesión LEEN. Nadie escribe desde la web.
-- Idempotente. Ejecutar completo en Supabase → SQL Editor.
-- VOLVER ATRÁS: ver el final del archivo.
-- =====================================================================

begin;

-- ---------------------------------------------------------------------
-- 1. Tablas
-- ---------------------------------------------------------------------
create table if not exists public.comex_embarques (
    id                       bigint generated always as identity primary key,
    estado                   text not null check (estado in ('activa', 'finalizada')),
    hoja                     text not null,          -- Importaciones, CI Blu, Exportaciones EE.UU., ...
    tipo_operacion           text,                   -- Importación | Exportación (según la pestaña)
    destino                  text,                   -- Colombia | Estados Unidos | México | Aruba
    fila                     integer,                -- fila del archivo (para ubicarla rápido)
    pais_origen              text,
    no_impo                  text,
    proveedor                text,
    factura                  text,
    orden_compra             text,
    via                      text,                   -- Marítimo | Aérea | (texto original si es otro)
    tipo                     text,                   -- LCL, 40HQ, Courrier...
    cantidad                 numeric,
    fecha_activacion         date,
    fecha_documentos         date,
    fecha_anticipo           date,
    fecha_pago_final         date,
    fecha_entrega_proveedor  date,
    fecha_reserva            date,
    fecha_salida             date,
    fecha_llegada_puerto     date,
    fecha_pago_impuestos     date,
    impuestos_estado         text,                   -- pagado | pendiente | no aplica | null
    fecha_levante            date,
    fecha_salida_transporte  date,
    fecha_bodega             date,                   -- activas: estimada · finalizadas: llegada
    observaciones            text,
    errores                  jsonb not null default '[]'::jsonb,  -- [{campo, valor}] fechas ilegibles
    crudo                    jsonb not null default '{}'::jsonb,  -- texto original de la fila
    sincronizado_en          timestamptz not null default now()
);
create index if not exists comex_embarques_estado_idx on public.comex_embarques (estado);

comment on table public.comex_embarques is
  'Embarques del Informe de Importaciones & Exportaciones (Drive). Se reemplaza completo en cada sincronización. Solo lectura para la web.';

-- Bitácora de sincronizaciones (para el sello "datos al ..." y para investigar fallas)
create table if not exists public.comex_sincronizaciones (
    id          bigint generated always as identity primary key,
    estado      text not null,
    filas       integer not null,
    origen      text not null,             -- 'apps_script' | 'sql'
    creado_en   timestamptz not null default now()
);

-- Token del sincronizador: solo la huella. Sin políticas RLS = invisible para la API.
create table if not exists public.comex_config (
    clave   text primary key,
    valor   text not null,
    actualizado_en timestamptz not null default now()
);

alter table public.comex_embarques        enable row level security;
alter table public.comex_sincronizaciones enable row level security;
alter table public.comex_config           enable row level security;

drop policy if exists comex_embarques_leer on public.comex_embarques;
create policy comex_embarques_leer on public.comex_embarques
    for select to authenticated using (true);

drop policy if exists comex_sincronizaciones_leer on public.comex_sincronizaciones;
create policy comex_sincronizaciones_leer on public.comex_sincronizaciones
    for select to authenticated using (true);

revoke all on public.comex_embarques, public.comex_sincronizaciones, public.comex_config from anon;
revoke insert, update, delete, truncate on public.comex_embarques, public.comex_sincronizaciones from authenticated;
revoke all on public.comex_config from authenticated;
grant select on public.comex_embarques, public.comex_sincronizaciones to authenticated;

-- ---------------------------------------------------------------------
-- 2. Lectura de fechas escritas a mano
-- ---------------------------------------------------------------------
-- Acepta: 25-sep-26 · 25-sept-2026 · 25/09/26 · 31-12-26 · 2026-09-25 · 25 sep 26
-- Devuelve NULL si está vacía, es una palabra (PENDIENTE, No Aplica) o no se entiende.
create or replace function public.comex_fecha(p_texto text)
returns date language plpgsql immutable set search_path to '' as $$
declare
    t text := lower(btrim(coalesce(p_texto, '')));
    m text[];
    mes int;
    anio int;
begin
    if t = '' then return null; end if;
    t := translate(t, 'áéíóú', 'aeiou');

    -- día-mes en letras-año
    m := regexp_match(t, '^(\d{1,2})[-/ .]+([a-z]{3,})\.?[-/ .]+(\d{2}|\d{4})$');
    if m is not null then
        mes := array_position(array['ene','feb','mar','abr','may','jun','jul','ago','sep','oct','nov','dic'], left(m[2], 3));
        if mes is null then
            mes := array_position(array['jan','feb','mar','apr','may','jun','jul','aug','sep','oct','nov','dec'], left(m[2], 3));
        end if;
        if mes is null then return null; end if;
        anio := m[3]::int; if anio < 100 then anio := anio + 2000; end if;
        return make_date(anio, mes, m[1]::int);
    end if;

    -- día-mes-año en números (en Colombia el día va primero)
    m := regexp_match(t, '^(\d{1,2})[-/.](\d{1,2})[-/.](\d{2}|\d{4})$');
    if m is not null then
        anio := m[3]::int; if anio < 100 then anio := anio + 2000; end if;
        return make_date(anio, m[2]::int, m[1]::int);
    end if;

    -- ISO (AAAA-MM-DD)
    m := regexp_match(t, '^(\d{4})-(\d{1,2})-(\d{1,2})$');
    if m is not null then
        return make_date(m[1]::int, m[2]::int, m[3]::int);
    end if;

    return null;
exception when others then
    return null;   -- 31-feb-26 y similares: fecha imposible, no se inventa
end; $$;

-- "7,069" → 7069 · "1.535" → 1535 · vacío o texto → NULL
create or replace function public.comex_numero(p_texto text)
returns numeric language plpgsql immutable set search_path to '' as $$
declare t text := regexp_replace(btrim(coalesce(p_texto, '')), '[\s.,]', '', 'g');
begin
    if t !~ '^-?\d+$' then return null; end if;
    return t::numeric;
end; $$;

-- Unifica la vía: Maritimo/Marítimo → Marítimo · Aéreo/Aérea → Aérea
create or replace function public.comex_via(p_texto text)
returns text language sql immutable set search_path to '' as $$
    select case
        when btrim(coalesce(p_texto, '')) = '' then null
        when translate(lower(p_texto), 'áéíóú', 'aeiou') like 'marit%' then 'Marítimo'
        when translate(lower(p_texto), 'áéíóú', 'aeiou') like 'aere%' then 'Aérea'
        when lower(p_texto) like '%terrestre%' then 'Terrestre'
        else btrim(p_texto)
    end $$;

-- Unifica el país: Peru → Perú · Turquia → Turquía · CHINA → China
create or replace function public.comex_pais(p_texto text)
returns text language sql immutable set search_path to '' as $$
    select case translate(lower(btrim(coalesce(p_texto, ''))), 'áéíóú', 'aeiou')
        when '' then null
        when 'peru' then 'Perú'
        when 'turquia' then 'Turquía'
        when 'china' then 'China'
        when 'colombia' then 'Colombia'
        when 'portugal' then 'Portugal'
        when 'india' then 'India'
        else initcap(btrim(p_texto))
    end $$;

-- Tipo de operación y destino según la pestaña del informe (decidido 2026-12-18)
create or replace function public.comex_operacion(p_hoja text)
returns text language sql immutable set search_path to '' as $$
    select case
        when translate(lower(btrim(coalesce(p_hoja, ''))), 'áéíóú', 'aeiou') like 'export%' then 'Exportación'
        when translate(lower(btrim(coalesce(p_hoja, ''))), 'áéíóú', 'aeiou') in ('importaciones', 'ci blu', 'ci blue') then 'Importación'
        else null
    end $$;

create or replace function public.comex_destino(p_hoja text)
returns text language sql immutable set search_path to '' as $$
    select case
        when translate(lower(btrim(coalesce(p_hoja, ''))), 'áéíóú', 'aeiou') in ('importaciones', 'ci blu', 'ci blue') then 'Colombia'
        when lower(p_hoja) like '%ee.uu%' or lower(p_hoja) like '%eeuu%' or lower(p_hoja) like '%estados unidos%' then 'Estados Unidos'
        when translate(lower(p_hoja), 'áéíóú', 'aeiou') like '%mexico%' then 'México'
        when lower(p_hoja) like '%aruba%' then 'Aruba'
        else null
    end $$;

-- ---------------------------------------------------------------------
-- 3. Reemplazo atómico de un estado completo
-- ---------------------------------------------------------------------
-- p_filas: arreglo JSON de objetos. Las llaves son los ENCABEZADOS del archivo
-- normalizados (minúsculas, sin tildes, sin espacios dobles). Si un encabezado
-- se repite, el segundo llega con sufijo " #2" (pasa con "Origen" en el
-- Consolidado: el primero es la pestaña de origen y el segundo el país).
-- En activas, cada fila trae "_hoja" con la pestaña de donde salió.
-- Se aceptan los dos nombres que usa el archivo para cada fecha.
create or replace function public.comex_reemplazar(p_estado text, p_filas jsonb, p_origen text default 'sql')
returns integer language plpgsql security definer set search_path to '' as $$
declare
    n integer;
begin
    if p_estado not in ('activa', 'finalizada') then
        raise exception 'Estado inválido: % (usa activa o finalizada)', p_estado;
    end if;
    if jsonb_typeof(p_filas) <> 'array' then
        raise exception 'p_filas debe ser un arreglo JSON';
    end if;
    -- Protección: un arreglo vacío casi siempre es un error de lectura (pestaña
    -- renombrada, permiso perdido). No se borra todo por eso.
    if jsonb_array_length(p_filas) = 0 then
        raise exception 'No llegaron filas para "%": no se borra nada. Revisa el nombre de la pestaña.', p_estado;
    end if;

    delete from public.comex_embarques where estado = p_estado;

    with f as (
        select x.r, x.ord::int as ord,
            -- llave → texto, probando los nombres alternativos del encabezado
            nullif(btrim(coalesce(x.r->>'fecha activacion importacion', x.r->>'fecha activacion')), '') as t_activacion,
            nullif(btrim(x.r->>'fecha documentos'), '') as t_documentos,
            nullif(btrim(x.r->>'fecha de anticipo'), '') as t_anticipo,
            nullif(btrim(x.r->>'fecha pago final'), '') as t_pago_final,
            nullif(btrim(x.r->>'fecha entrega proveedor'), '') as t_entrega,
            nullif(btrim(x.r->>'fecha reserva'), '') as t_reserva,
            nullif(btrim(coalesce(x.r->>'fecha de salida origen', x.r->>'fecha de salida')), '') as t_salida,
            nullif(btrim(x.r->>'fecha de llegada a puerto'), '') as t_puerto,
            nullif(btrim(coalesce(x.r->>'fecha pago impuestos', x.r->>'pago impuestos')), '') as t_impuestos,
            nullif(btrim(x.r->>'fecha levante'), '') as t_levante,
            nullif(btrim(x.r->>'fecha salida transporte'), '') as t_transporte,
            nullif(btrim(x.r->>'fecha estimada de llegada a la bodega'), '') as t_bodega
        from jsonb_array_elements(p_filas) with ordinality as x(r, ord)
    ), g as (
        select f.*,
            case when p_estado = 'finalizada' then coalesce(nullif(btrim(r->>'origen'), ''), 'Sin pestaña')
                 else coalesce(nullif(btrim(r->>'_hoja'), ''), 'Importaciones') end as v_hoja,
            case when p_estado = 'finalizada' then r->>'origen #2' else r->>'origen' end as v_pais
        from f
    )
    insert into public.comex_embarques (
        estado, hoja, tipo_operacion, destino, fila, pais_origen, no_impo, proveedor, factura, orden_compra, via, tipo, cantidad,
        fecha_activacion, fecha_documentos, fecha_anticipo, fecha_pago_final, fecha_entrega_proveedor,
        fecha_reserva, fecha_salida, fecha_llegada_puerto, fecha_pago_impuestos, impuestos_estado,
        fecha_levante, fecha_salida_transporte, fecha_bodega, observaciones, errores, crudo)
    select
        p_estado,
        v_hoja,
        public.comex_operacion(v_hoja),
        public.comex_destino(v_hoja),
        coalesce((r->>'_fila')::int, ord + 1),
        public.comex_pais(v_pais),
        nullif(btrim(r->>'no. impo'), ''),
        nullif(btrim(r->>'proveedor'), ''),
        nullif(regexp_replace(btrim(r->>'factura - referencia'), '\s{2,}', ' ', 'g'), ''),
        nullif(regexp_replace(btrim(r->>'orden de compra'), '\s{2,}', ' ', 'g'), ''),
        public.comex_via(r->>'via'),
        nullif(btrim(r->>'tipo'), ''),
        public.comex_numero(r->>'cantidad'),
        public.comex_fecha(t_activacion), public.comex_fecha(t_documentos), public.comex_fecha(t_anticipo),
        public.comex_fecha(t_pago_final), public.comex_fecha(t_entrega), public.comex_fecha(t_reserva),
        public.comex_fecha(t_salida), public.comex_fecha(t_puerto), public.comex_fecha(t_impuestos),
        case
            when t_impuestos is null then null
            when lower(t_impuestos) like 'pend%' then 'pendiente'
            when lower(translate(t_impuestos, 'á', 'a')) in ('no aplica', 'n/a', 'na') then 'no aplica'
            when public.comex_fecha(t_impuestos) is not null then 'pagado'
            else null
        end,
        public.comex_fecha(t_levante), public.comex_fecha(t_transporte), public.comex_fecha(t_bodega),
        nullif(btrim(r->>'observaciones'), ''),
        -- Fechas escritas pero ilegibles (no cuenta PENDIENTE / No Aplica / N/A)
        coalesce((
            select jsonb_agg(jsonb_build_object('campo', c.campo, 'valor', c.valor))
            from (values
                ('Fecha activación', t_activacion), ('Fecha documentos', t_documentos),
                ('Fecha anticipo', t_anticipo), ('Fecha pago final', t_pago_final),
                ('Fecha entrega proveedor', t_entrega), ('Fecha reserva', t_reserva),
                ('Fecha salida', t_salida), ('Fecha llegada a puerto', t_puerto),
                ('Fecha pago impuestos', t_impuestos), ('Fecha levante', t_levante),
                ('Fecha salida transporte', t_transporte), ('Fecha bodega', t_bodega)
            ) as c(campo, valor)
            where c.valor is not null
              and public.comex_fecha(c.valor) is null
              and lower(translate(c.valor, 'á', 'a')) !~ '^(pend|no aplica|n/?a$|-$)'
        ), '[]'::jsonb),
        r
    from g;

    get diagnostics n = row_count;
    insert into public.comex_sincronizaciones (estado, filas, origen) values (p_estado, n, p_origen);
    return n;
end; $$;

revoke all on function public.comex_reemplazar(text, jsonb, text) from public, anon, authenticated;

-- ---------------------------------------------------------------------
-- 4. Puerta del sincronizador (Apps Script) protegida con token
-- ---------------------------------------------------------------------
create or replace function public.comex_cargar(p_token text, p_estado text, p_filas jsonb)
returns integer language plpgsql security definer set search_path to '' as $$
declare
    huella text;
begin
    select valor into huella from public.comex_config where clave = 'token_sync_sha256';
    if huella is null
       or p_token is null
       or length(p_token) < 32
       or encode(extensions.digest(p_token, 'sha256'), 'hex') <> huella then
        raise exception 'Token de sincronización inválido' using errcode = '28000';
    end if;
    return public.comex_reemplazar(p_estado, p_filas, 'apps_script');
end; $$;

revoke all on function public.comex_cargar(text, text, jsonb) from public;
grant execute on function public.comex_cargar(text, text, jsonb) to anon, authenticated;

-- Genera un token nuevo (anula el anterior). Ejecutar SOLO en el SQL Editor:
--   select public.comex_nuevo_token();
-- Copia el resultado a las propiedades del script de Apps Script (TOKEN_SYNC).
create or replace function public.comex_nuevo_token()
returns text language plpgsql security definer set search_path to '' as $$
declare
    token text := encode(extensions.gen_random_bytes(32), 'hex');
begin
    insert into public.comex_config (clave, valor, actualizado_en)
    values ('token_sync_sha256', encode(extensions.digest(token, 'sha256'), 'hex'), now())
    on conflict (clave) do update set valor = excluded.valor, actualizado_en = now();
    return token;
end; $$;
revoke all on function public.comex_nuevo_token() from public, anon, authenticated;

revoke all on function public.comex_fecha(text), public.comex_numero(text),
    public.comex_via(text), public.comex_pais(text),
    public.comex_operacion(text), public.comex_destino(text) from anon;

-- Si la tabla ya existía de una versión anterior de este script
alter table public.comex_embarques add column if not exists tipo_operacion text;
alter table public.comex_embarques add column if not exists destino text;
update public.comex_embarques
   set tipo_operacion = public.comex_operacion(hoja), destino = public.comex_destino(hoja)
 where tipo_operacion is null;

commit;

-- ---------------------------------------------------------------------
-- VERIFICACIÓN (solo lectura)
-- ---------------------------------------------------------------------
-- select public.comex_fecha('25-sep-26'), public.comex_fecha('31-12-26'),
--        public.comex_fecha('PENDIENTE'), public.comex_fecha('30-0626');
--   → 2026-09-25 | 2026-12-31 | null | null
-- select estado, hoja, count(*), sum(jsonb_array_length(errores)) as fechas_ilegibles
--   from public.comex_embarques group by 1, 2 order by 1, 2;
-- select * from public.comex_sincronizaciones order by id desc limit 5;

-- ---------------------------------------------------------------------
-- VOLVER ATRÁS (borra todo lo de este script; el archivo de Drive no se toca)
-- ---------------------------------------------------------------------
-- begin;
-- drop function if exists public.comex_cargar(text, text, jsonb);
-- drop function if exists public.comex_nuevo_token();
-- drop function if exists public.comex_reemplazar(text, jsonb, text);
-- drop function if exists public.comex_fecha(text), public.comex_numero(text),
--     public.comex_via(text), public.comex_pais(text), public.comex_operacion(text), public.comex_destino(text);
-- drop table if exists public.comex_embarques, public.comex_sincronizaciones, public.comex_config;
-- commit;
