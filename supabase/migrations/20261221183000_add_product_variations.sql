-- ShopLink Nigeria: flexible product option groups and purchasable combinations.
-- Existing product rows remain valid; empty arrays mean a product has no variations.
alter table public.products
  add column if not exists option_groups jsonb not null default '[]'::jsonb,
  add column if not exists variant_combinations jsonb not null default '[]'::jsonb;

do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conname = 'products_option_groups_is_array'
      and conrelid = 'public.products'::regclass
  ) then
    alter table public.products
      add constraint products_option_groups_is_array
      check (jsonb_typeof(option_groups) = 'array');
  end if;

  if not exists (
    select 1 from pg_constraint
    where conname = 'products_variant_combinations_is_array'
      and conrelid = 'public.products'::regclass
  ) then
    alter table public.products
      add constraint products_variant_combinations_is_array
      check (jsonb_typeof(variant_combinations) = 'array');
  end if;
end $$;

comment on column public.products.option_groups is
  'Vendor-defined product options, e.g. Size or Colour. Each group has id, name, and values [{id,label}].';
comment on column public.products.variant_combinations is
  'Purchasable option combinations. Each row has id, selections {groupId:valueId}, price, and is_available.';
