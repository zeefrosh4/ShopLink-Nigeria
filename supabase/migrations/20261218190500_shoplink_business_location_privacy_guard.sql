alter table public.shops
  add constraint shops_location_privacy_check check (
    business_type = 'physical_shop'
    or (street_address is null and shop_number is null and market_name is null and maps_url is null)
  );
