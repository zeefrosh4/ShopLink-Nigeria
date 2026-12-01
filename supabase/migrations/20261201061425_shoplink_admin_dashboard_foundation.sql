-- ShopLink Nigeria: first platform administrator and protected admin overview.
insert into public.admin_users (user_id)
select id from auth.users
where lower(email) = lower('habeebatondasamson@gmail.com')
on conflict (user_id) do nothing;

create or replace function public.admin_dashboard_data()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare result jsonb;
begin
  if auth.uid() is null
     or not exists (select 1 from public.admin_users au where au.user_id = auth.uid()) then
    raise exception 'Not authorized to view ShopLink administration data'
      using errcode = '42501';
  end if;

  select jsonb_build_object(
    'registered_vendors', (select count(*) from auth.users),
    'joined_today', (select count(*) from auth.users where created_at >= (date_trunc('day', now() at time zone 'Africa/Lagos') at time zone 'Africa/Lagos')),
    'joined_this_week', (select count(*) from auth.users where created_at >= (date_trunc('week', now() at time zone 'Africa/Lagos') at time zone 'Africa/Lagos')),
    'joined_this_month', (select count(*) from auth.users where created_at >= (date_trunc('month', now() at time zone 'Africa/Lagos') at time zone 'Africa/Lagos')),
    'total_shops', (select count(*) from public.shops),
    'published_shops', (select count(*) from public.shops where status = 'published'),
    'draft_shops', (select count(*) from public.shops where status = 'draft'),
    'paused_shops', (select count(*) from public.shops where status = 'paused'),
    'total_products', (select count(*) from public.products),
    'published_products', (select count(*) from public.products where status = 'published'),
    'recent_vendors', coalesce((
      select jsonb_agg(jsonb_build_object('display_name', coalesce(p.display_name, 'Vendor'), 'email', u.email, 'created_at', u.created_at) order by u.created_at desc)
      from (select id, email, created_at from auth.users order by created_at desc limit 8) u
      left join public.profiles p on p.id = u.id
    ), '[]'::jsonb),
    'recent_shops', coalesce((
      select jsonb_agg(jsonb_build_object('name', s.name, 'slug', s.slug, 'status', s.status, 'created_at', s.created_at) order by s.created_at desc)
      from (select name, slug, status, created_at from public.shops order by created_at desc limit 8) s
    ), '[]'::jsonb)
  ) into result;
  return result;
end;
$$;

revoke all on function public.admin_dashboard_data() from public, anon;
grant execute on function public.admin_dashboard_data() to authenticated;
