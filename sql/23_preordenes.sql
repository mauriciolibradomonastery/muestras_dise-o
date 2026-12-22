-- =====================================================================
-- 23 · PRE-ÓRDENES DE COMPRA (hoja "OC" de PREORDEN.xlsm)  ·  Monastery
-- ---------------------------------------------------------------------
-- QUÉ HACE
--   Crea la tabla preordenes: una fila por pre-orden, con sus referencias
--   tomadas de simulaciones guardadas (sim_simulaciones).
--
-- POR QUÉ LA BASE COPIA EL SIMULADOR (y no la página)
--   Presidencia firma confiando en que el precio, el PVP y el margen salieron
--   del simulador. Si la página enviara esos valores, cualquiera podría
--   cambiarlos desde la consola del navegador. Aquí la página solo dice QUÉ
--   simulación usó (sim_id); el trigger lee la simulación y copia los valores.
--   La copia queda congelada: si la simulación se elimina después, la pre-orden
--   sigue mostrando la cotización con que se firmó.
--
-- CÁLCULOS (los hace la base; la página solo los adelanta en pantalla)
--   Valor O.C = suma de (cantidad × precio de compra) de cada referencia.
--     OJO: el Excel multiplicaba total de cantidades × suma de precios (L78),
--     que solo da bien con UNA referencia.
--   Anticipo  = Valor O.C × % anticipo.     Balance = Valor O.C − Anticipo.
--   Una pre-orden tiene UNA sola moneda: no se pueden sumar USD con COP.
--
-- PERMISOS: iguales a los del simulador. Con sesión: leer y crear.
--   Cambiar o eliminar: quien la creó o un editor de costeo.
-- NO TOCA ninguna tabla existente. Idempotente. Requiere el script 19.
-- =====================================================================

begin;

create table if not exists public.preordenes (
    id               bigint generated always as identity primary key,
    po               text,
    fecha            date        not null,
    desarrollador    text,
    proveedor        text,
    termino_pago     text,
    anticipo_pct     numeric     not null default 0,      -- 0.3 = 30 %
    fecha_bodega     date,
    orden_compra     text,
    fecha_envio_oc   date,
    coleccion        text,
    confirmaciones   jsonb       not null default '{}',   -- {"ficha_tecnica": "SI", ...}
    referencias      jsonb       not null,                -- líneas del cuadro (ver trigger)
    fotos            text[]      not null default '{}',   -- sin uso hoy: la página muestra el resumen del simulador, no fotos
    observaciones    text,
    -- Lo que sigue lo pone SIEMPRE el trigger; lo que envíe la página se ignora
    simuladores      jsonb       not null default '[]',   -- copia congelada de cada simulación usada
    moneda           text        not null,
    unidades         integer     not null,
    valor_oc         numeric     not null,
    anticipo         numeric     not null,
    balance          numeric     not null,
    version          integer     not null default 1,      -- evita que dos personas se pisen los cambios
    creado_por       text,
    creado_en        timestamptz not null default now(),
    actualizado_por  text,
    actualizado_en   timestamptz not null default now(),
    constraint preordenes_anticipo_rango check (anticipo_pct between 0 and 1),
    constraint preordenes_moneda check (moneda in ('USD', 'COP')),
    constraint preordenes_max_fotos check (cardinality(fotos) <= 3)
);

-- Dos pre-órdenes no pueden compartir PO. Vacía sí se permite (borrador sin número).
create unique index if not exists preordenes_po_unica on public.preordenes (upper(po)) where po is not null;
create index if not exists preordenes_creado_en_idx on public.preordenes (creado_en desc);

create or replace function public.preorden_preparar()
returns trigger language plpgsql set search_path to '' as $$
declare
    v_correo  text := lower(coalesce(auth.jwt() ->> 'email', 'supabase (panel)'));
    v_lineas  jsonb := '[]';
    v_copias  jsonb := '[]';
    v_linea   jsonb;
    v_copia   jsonb;
    v_sim_id  bigint;
    v_cant    numeric;
    v_precio  numeric;
    v_moneda  text;
    v_n       integer := 0;
begin
    -- 1. Autoría y versión: nadie firma por otro
    if tg_op = 'INSERT' then
        new.creado_por := v_correo;
        new.creado_en  := now();
        new.version    := 1;
    else
        new.creado_por := old.creado_por;
        new.creado_en  := old.creado_en;
        new.version    := old.version + 1;
    end if;
    new.actualizado_por := v_correo;
    new.actualizado_en  := now();

    -- 2. Limpieza de textos ("" → null, para que la regla de PO única funcione)
    new.po            := nullif(btrim(new.po), '');
    new.desarrollador := nullif(btrim(new.desarrollador), '');
    new.proveedor     := nullif(btrim(new.proveedor), '');
    new.termino_pago  := nullif(btrim(new.termino_pago), '');
    new.orden_compra  := nullif(btrim(new.orden_compra), '');
    new.coleccion     := nullif(btrim(new.coleccion), '');
    new.observaciones := nullif(btrim(new.observaciones), '');
    new.fotos         := coalesce(new.fotos, '{}');
    if exists (select 1 from unnest(new.fotos) f where f is null or f not like 'https://%') then
        raise exception 'Hay una foto con un enlace no válido.';
    end if;

    -- 3. Referencias
    if new.referencias is null or jsonb_typeof(new.referencias) <> 'array' or jsonb_array_length(new.referencias) = 0 then
        raise exception 'La pre-orden necesita al menos una referencia del simulador.';
    end if;
    if jsonb_array_length(new.referencias) > 6 then
        raise exception 'Máximo 6 referencias por pre-orden.';
    end if;

    new.moneda := null; new.unidades := 0; new.valor_oc := 0;

    for v_linea in select value from jsonb_array_elements(new.referencias) loop
        v_n := v_n + 1;
        v_sim_id := (v_linea ->> 'sim_id')::bigint;
        if v_sim_id is null then
            raise exception 'La referencia % no viene de una simulación guardada.', v_n;
        end if;

        -- Copia: la ya incluida en esta pasada → la congelada antes → la simulación actual
        v_copia := (select c from jsonb_array_elements(v_copias) c where (c ->> 'id')::bigint = v_sim_id limit 1);
        if v_copia is null then
            if tg_op = 'UPDATE' then
                v_copia := (select c from jsonb_array_elements(old.simuladores) c where (c ->> 'id')::bigint = v_sim_id limit 1);
            end if;
            if v_copia is null then
                select to_jsonb(s) into v_copia from public.sim_simulaciones s where s.id = v_sim_id;
            end if;
            if v_copia is null then
                raise exception 'La simulación de la referencia % ya no existe. Elige otra.', v_n;
            end if;
            v_copias := v_copias || jsonb_build_array(v_copia);
        end if;

        v_cant   := (v_linea ->> 'cantidad')::numeric;
        v_precio := (v_copia #>> '{entradas,fob}')::numeric;
        v_moneda := v_copia #>> '{resultados,moneda}';
        if v_cant is null or v_cant <= 0 or v_cant <> trunc(v_cant) then
            raise exception 'La cantidad de la referencia % debe ser un número entero mayor que 0.', v_n;
        end if;
        if v_precio is null or v_precio <= 0 or v_moneda is null then
            raise exception 'La simulación de la referencia % no tiene costo FOB o moneda.', v_n;
        end if;
        if new.moneda is not null and new.moneda <> v_moneda then
            raise exception 'No se pueden mezclar monedas (% y %) en una misma pre-orden.', new.moneda, v_moneda;
        end if;

        new.moneda   := v_moneda;
        new.unidades := new.unidades + v_cant::integer;
        new.valor_oc := new.valor_oc + v_cant * v_precio;

        v_lineas := v_lineas || jsonb_build_array(jsonb_build_object(
            'sim_id',        v_sim_id,
            'referencia',    coalesce(nullif(btrim(v_linea ->> 'referencia'), ''), v_copia ->> 'nombre_referencia'),
            'sku',           nullif(btrim(v_linea ->> 'sku'), ''),
            'cantidad',      v_cant::integer,
            'precio',        v_precio,
            'pvp',           (v_copia #>> '{entradas,pvp}')::numeric,
            'margen',        (v_copia ->> 'margen')::numeric,
            'tela',          nullif(btrim(v_linea ->> 'tela'), ''),
            'tela_fecha',    nullif(v_linea ->> 'tela_fecha', ''),
            'insumos',       nullif(btrim(v_linea ->> 'insumos'), ''),
            'insumos_fecha', nullif(v_linea ->> 'insumos_fecha', '')));
    end loop;

    new.referencias  := v_lineas;
    new.simuladores  := v_copias;
    new.anticipo_pct := coalesce(new.anticipo_pct, 0);
    new.valor_oc     := round(new.valor_oc, 2);
    new.anticipo     := round(new.valor_oc * new.anticipo_pct, 2);
    new.balance      := new.valor_oc - new.anticipo;
    return new;
end; $$;

drop trigger if exists trg_preordenes_preparar on public.preordenes;
create trigger trg_preordenes_preparar
    before insert or update on public.preordenes
    for each row execute function public.preorden_preparar();

alter table public.preordenes enable row level security;

drop policy if exists "leer" on public.preordenes;
create policy "leer" on public.preordenes
    for select to authenticated using (true);

drop policy if exists "guardar" on public.preordenes;
create policy "guardar" on public.preordenes
    for insert to authenticated with check (true);   -- el autor lo fija el trigger

drop policy if exists "cambiar autor o editor" on public.preordenes;
create policy "cambiar autor o editor" on public.preordenes
    for update to authenticated
    using (creado_por = lower(coalesce(auth.jwt() ->> 'email', '')) or public.es_editor_costeo())
    with check (creado_por = lower(coalesce(auth.jwt() ->> 'email', '')) or public.es_editor_costeo());

drop policy if exists "borrar autor o editor" on public.preordenes;
create policy "borrar autor o editor" on public.preordenes
    for delete to authenticated
    using (creado_por = lower(coalesce(auth.jwt() ->> 'email', '')) or public.es_editor_costeo());

-- Primero se quita todo: Supabase concede por defecto permisos de más (incluido TRUNCATE).
revoke all on public.preordenes from anon, authenticated;
grant select, insert, update, delete on public.preordenes to authenticated;

commit;

-- VERIFICACIÓN (solo lectura). Esperado: rls = true, politicas = 4, triggers = 1, anon = false.
select (select relrowsecurity from pg_class where oid = 'public.preordenes'::regclass)                          as rls,
       (select count(*) from pg_policies where schemaname = 'public' and tablename = 'preordenes')              as politicas,
       (select count(*) from pg_trigger where tgrelid = 'public.preordenes'::regclass and not tgisinternal)     as triggers,
       has_table_privilege('anon', 'public.preordenes', 'select')                                               as anon;

-- VOLVER ATRÁS (borra las pre-órdenes guardadas):
--   drop table if exists public.preordenes;
--   drop function if exists public.preorden_preparar();
