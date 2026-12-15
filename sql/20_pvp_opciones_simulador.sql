-- =====================================================================
-- 20 · LISTA DE PVP DEL SIMULADOR (reemplaza sim_rangos_pvp)  ·  Monastery
-- ---------------------------------------------------------------------
-- QUÉ HACE
--   1. Borra sim_rangos_pvp (script 19). Estaba VACÍA y ninguna página la usa:
--      se diseñó con mínimo/máximo/sugerido, pero el negocio maneja una LISTA
--      de precios por sublínea + género (decidido 2026-12-15).
--   2. Crea sim_pvp_opciones: UNA FILA POR PRECIO. Así una combinación puede
--      tener 1, 3 o 10 precios sin cambiar la tabla (con columnas PVP 1..PVP 4
--      habría que agregar columnas el día que aparezca un quinto precio).
--   3. Carga los 100 precios del archivo wip_margenes_minimos_rows.xlsx
--      (columnas PVP 1..PVP 4), enviado por Mauricio el 2026-12-15.
--
-- CÓMO LA USA EL SIMULADOR
--   Al elegir sublínea + género, el campo PVP muestra la lista de precios de esa
--   combinación; si no hay para ese género, usa la fila sin género (''), igual que
--   wip_margenes_minimos. El usuario también puede digitar un PVP distinto.
--
-- PERMISOS: todos los usuarios con sesión LEEN; solo editores de costeo
--   (es_editor_costeo()) agregan/cambian/borran. Se sella quién y cuándo.
--
-- Idempotente. Ejecutar completo en Supabase → SQL Editor.
-- =====================================================================

begin;

-- 1. Retirar la tabla anterior SOLO si está vacía (protección: nunca borrar datos).
do $$
begin
    if to_regclass('public.sim_rangos_pvp') is not null then
        if exists (select 1 from public.sim_rangos_pvp) then
            raise exception 'sim_rangos_pvp tiene datos: no se borra. Revisar antes de continuar.';
        end if;
        drop table public.sim_rangos_pvp;
    end if;
end $$;
drop function if exists public.sim_normalizar_rango();

-- 2. Nueva tabla: una fila por precio.
create table if not exists public.sim_pvp_opciones (
    sublinea         text          not null,
    genero           text          not null default '',   -- '' = aplica a cualquier género
    pvp              numeric(14,2) not null check (pvp > 0),
    actualizado_en   timestamptz   not null default now(),
    actualizado_por  text,
    primary key (sublinea, genero, pvp)
);

-- Claves en MAYÚSCULAS y sin espacios sobrantes (" pant" = "PANT").
create or replace function public.sim_normalizar_pvp()
returns trigger language plpgsql set search_path to '' as $$
begin
    new.sublinea := upper(btrim(new.sublinea));
    new.genero   := upper(btrim(coalesce(new.genero, '')));
    if new.sublinea = '' then
        raise exception 'La sublínea no puede quedar vacía.';
    end if;
    return new;
end; $$;

drop trigger if exists trg_sim_pvp_normalizar on public.sim_pvp_opciones;
create trigger trg_sim_pvp_normalizar
    before insert or update on public.sim_pvp_opciones
    for each row execute function public.sim_normalizar_pvp();

drop trigger if exists trg_sim_pvp_sello on public.sim_pvp_opciones;
create trigger trg_sim_pvp_sello
    before insert or update on public.sim_pvp_opciones
    for each row execute function public.sellar_cambio_costeo();

alter table public.sim_pvp_opciones enable row level security;

drop policy if exists "leer" on public.sim_pvp_opciones;
create policy "leer" on public.sim_pvp_opciones
    for select to authenticated using (true);

drop policy if exists "editar solo editores" on public.sim_pvp_opciones;
create policy "editar solo editores" on public.sim_pvp_opciones
    for all to authenticated
    using (public.es_editor_costeo())
    with check (public.es_editor_costeo());

revoke all on public.sim_pvp_opciones from anon;
grant select, insert, update, delete on public.sim_pvp_opciones to authenticated;

-- 3. Carga inicial (100 precios). "on conflict do nothing": correrlo otra vez no duplica.
insert into public.sim_pvp_opciones (sublinea, genero, pvp) values
    ('BACK PACK','MEN',790000),
    ('BACK PACK','MEN',850000),
    ('BACK PACK','UNISEX',790000),
    ('BACK PACK','UNISEX',850000),
    ('BELT','MEN',390000),
    ('BODY','WOMEN',420000),
    ('BODY','WOMEN',450000),
    ('BOXER','MEN',90000),
    ('BOXER','MEN',250000),
    ('BRA','WOMEN',180000),
    ('CAP','MEN',350000),
    ('CAP','MEN',390000),
    ('CAP','WOMEN',350000),
    ('CARD HOLDER','',285000),
    ('CARD HOLER','',285000),
    ('CROPTOP','WOMEN',290000),
    ('CROPTOP','WOMEN',320000),
    ('CROPTOP','WOMEN',350000),
    ('DRESS','WOMEN',510000),
    ('DUFFLE BAG','MEN',790000),
    ('FANNY PACK','MEN',650000),
    ('FANNY PACK','MEN',730000),
    ('HANDLE BAG','WOMEN',550000),
    ('HAT','',290000),
    ('HOODIE','MEN',650000),
    ('HOODIE','MEN',710000),
    ('HOODIE','WOMEN',450000),
    ('HOODIE','WOMEN',790000),
    ('JACKET','MEN',890000),
    ('JACKET','MEN',990000),
    ('JACKET','WOMEN',690000),
    ('JACKET','WOMEN',790000),
    ('JEAN','MEN',690000),
    ('JEAN','MEN',790000),
    ('JEAN','MEN',850000),
    ('JEAN','WOMEN',690000),
    ('JOGGER','MEN',690000),
    ('JOGGER','WOMEN',690000),
    ('KNITTED DRESS','',510000),
    ('KNITTED TOP','',420000),
    ('LEGGIN','WOMEN',320000),
    ('LONG SLEEVE','',320000),
    ('LUGGAGE','',1900000),
    ('PANT','MEN',610000),
    ('PANT','MEN',650000),
    ('PANT','MEN',790000),
    ('PANT','WOMEN',490000),
    ('PANT','WOMEN',590000),
    ('PANT','WOMEN',750000),
    ('PANTY','WOMEN',100000),
    ('POLO','MEN',410000),
    ('POLO','MEN',450000),
    ('POLO','MEN',490000),
    ('POLO','WOMEN',395000),
    ('SANDAL','UNISEX',390000),
    ('SANDAL','UNISEX',430000),
    ('SHIRT','MEN',530000),
    ('SHORT','MEN',390000),
    ('SHORT','MEN',450000),
    ('SHORT','MEN',470000),
    ('SHORT','WOMEN',390000),
    ('SHOULDER BAG','WOMEN',550000),
    ('SHOULDER BAG','WOMEN',650000),
    ('SKIRT','WOMEN',390000),
    ('SNEAKER','MEN',999900),
    ('SNEAKER','MEN',1200000),
    ('SNEAKER','WOMEN',690000),
    ('SNEAKER','WOMEN',790000),
    ('SOCKS','',95000),
    ('STILETTO','',1600000),
    ('SWEATSHIRT','MEN',690000),
    ('SWIM SHORT','MEN',430000),
    ('SWIM SHORT','MEN',450000),
    ('SWIN SHORT','MEN',430000),
    ('SWIN SHORT','MEN',450000),
    ('T-SHIRT','',380000),
    ('T-SHIRT','',450000),
    ('T-SHIRT','',490000),
    ('T-SHIRT','',550000),
    ('T-SHIRT','MEN',380000),
    ('T-SHIRT','MEN',450000),
    ('T-SHIRT','MEN',490000),
    ('T-SHIRT','MEN',550000),
    ('T-SHIRT','WOMEN',330000),
    ('T-SHIRT','WOMEN',350000),
    ('T-SHIRT MEN','MEN',380000),
    ('T-SHIRT MEN','MEN',450000),
    ('T-SHIRT MEN','MEN',490000),
    ('T-SHIRT MEN','MEN',550000),
    ('T-SHIRT OVERSIZED','MEN',490000),
    ('T-SHIRT OVERSIZED','MEN',540000),
    ('T-SHIRT OVERSIZED','MEN',590000),
    ('T-SHIRT PACK','MEN',710000),
    ('T-SHIRT WOMEN','WOMEN',330000),
    ('T-SHIRT WOMEN','WOMEN',350000),
    ('TOP','WOMEN',320000),
    ('TOP','WOMEN',350000),
    ('TOP','WOMEN',420000),
    ('VEST','WOMEN',490000),
    ('WALLET','MEN',280000)
on conflict (sublinea, genero, pvp) do nothing;

commit;

-- ---------------------------------------------------------------------
-- VERIFICACIÓN (solo lectura). Esperado: 100 precios en 57 combinaciones;
-- sim_rangos_pvp ya no existe (null).
-- ---------------------------------------------------------------------
select count(*) as precios,
       count(distinct (sublinea, genero)) as combinaciones,
       to_regclass('public.sim_rangos_pvp') as tabla_anterior
  from public.sim_pvp_opciones;

-- Vista rápida, igual que el Excel (PVP 1..n en una celda):
-- select sublinea, genero, string_agg(to_char(pvp, 'FM9G999G999'), ' · ' order by pvp)
--   from public.sim_pvp_opciones group by 1, 2 order by 1, 2;

-- ---------------------------------------------------------------------
-- VOLVER ATRÁS
--   drop table if exists public.sim_pvp_opciones;
--   drop function if exists public.sim_normalizar_pvp();
--   (y, si se quiere la tabla anterior, volver a correr la sección 1 de sql/19)
-- =====================================================================
