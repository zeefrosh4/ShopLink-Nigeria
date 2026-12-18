alter table public.shops
  add column if not exists business_type text not null default 'online_only',
  add column if not exists street_address text,
  add column if not exists shop_number text,
  add column if not exists market_name text,
  add column if not exists maps_url text,
  add column if not exists delivery_scope text not null default 'not_available',
  add column if not exists delivery_states text[] not null default '{}'::text[],
  add column if not exists offers_pickup boolean not null default false,
  add column if not exists delivery_methods text[] not null default '{}'::text[];

alter table public.shops
  drop constraint if exists shops_business_type_check,
  drop constraint if exists shops_delivery_scope_check,
  drop constraint if exists shops_maps_url_check,
  drop constraint if exists shops_delivery_methods_check,
  drop constraint if exists shops_location_privacy_check;
alter table public.shops
  add constraint shops_business_type_check check (business_type in ('physical_shop','home_based','online_only')),
  add constraint shops_delivery_scope_check check (delivery_scope in ('same_state','selected_states','nationwide','not_available')),
  add constraint shops_maps_url_check check (
    maps_url is null
    or maps_url like 'https://maps.app.goo.gl/%'
    or maps_url like 'https://www.google.com/maps%'
    or maps_url like 'https://google.com/maps%'
    or maps_url like 'https://maps.google.com/maps%'
  ),
  add constraint shops_delivery_methods_check check (delivery_methods <@ array['seller_arranged','third_party']::text[]),
  add constraint shops_location_privacy_check check (
    business_type = 'physical_shop'
    or (street_address is null and shop_number is null and market_name is null and maps_url is null)
  );
