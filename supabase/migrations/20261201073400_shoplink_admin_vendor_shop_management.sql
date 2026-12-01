create table if not exists public.admin_action_logs (
  id bigint generated always as identity primary key,
  admin_user_id uuid not null references auth.users(id) on delete restrict,
  target_shop_id uuid references public.shops(id) on delete set null,
  action text not null check (action in ('shop_paused','shop_restored')),
  reason text not null check (length(btrim(reason)) between 3 and 500),
  previous_status text not null,
  new_status text not null,
  created_at timestamptz not null default now()
);
alter table public.admin_action_logs enable row level security;
revoke all on table public.admin_action_logs from public, anon, authenticated;
drop policy if exists "Admin action history is not available to client roles" on public.admin_action_logs;
create policy "Admin action history is not available to client roles" on public.admin_action_logs for all to anon, authenticated using (false) with check (false);

create or replace function public.admin_management_data()
returns jsonb language plpgsql security definer set search_path = '' as $$
declare result jsonb;
begin
  if auth.uid() is null or not exists (select 1 from public.admin_users au where au.user_id = auth.uid()) then
    raise exception 'Not authorized to manage ShopLink' using errcode = '42501';
  end if;
  select jsonb_build_object(
    'vendors', coalesce((select jsonb_agg(jsonb_build_object('user_id',u.id,'display_name',coalesce(p.display_name,'Vendor'),'email',u.email,'joined_at',u.created_at,'shop_name',s.name,'shop_slug',s.slug,'shop_status',s.status) order by u.created_at desc) from auth.users u left join public.profiles p on p.id=u.id left join public.shops s on s.owner_id=u.id),'[]'::jsonb),
    'shops', coalesce((select jsonb_agg(jsonb_build_object('id',s.id,'name',s.name,'slug',s.slug,'status',s.status,'created_at',s.created_at,'vendor_name',coalesce(p.display_name,'Vendor'),'vendor_email',u.email,'product_count',(select count(*) from public.products pr where pr.shop_id=s.id),'products',coalesce((select jsonb_agg(jsonb_build_object('name',pr.name,'status',pr.status,'is_available',pr.is_available) order by pr.created_at desc) from public.products pr where pr.shop_id=s.id),'[]'::jsonb)) order by s.created_at desc) from public.shops s join auth.users u on u.id=s.owner_id left join public.profiles p on p.id=u.id),'[]'::jsonb),
    'actions',coalesce((select jsonb_agg(jsonb_build_object('action',l.action,'reason',l.reason,'previous_status',l.previous_status,'new_status',l.new_status,'created_at',l.created_at,'shop_name',coalesce(s.name,'Shop no longer available'),'admin_email',u.email) order by l.created_at desc) from (select * from public.admin_action_logs order by created_at desc limit 20) l left join public.shops s on s.id=l.target_shop_id left join auth.users u on u.id=l.admin_user_id),'[]'::jsonb)
  ) into result;
  return result;
end; $$;

create or replace function public.admin_set_shop_status(p_shop_id uuid,p_status text,p_reason text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_previous text; v_shop_name text;
begin
  if auth.uid() is null or not exists (select 1 from public.admin_users au where au.user_id=auth.uid()) then raise exception 'Not authorized to manage ShopLink' using errcode='42501'; end if;
  if p_status not in ('paused','published') then raise exception 'Only pause or restore actions are allowed'; end if;
  if p_reason is null or length(btrim(p_reason)) not between 3 and 500 then raise exception 'Please provide a reason between 3 and 500 characters'; end if;
  select status,name into v_previous,v_shop_name from public.shops where id=p_shop_id for update;
  if not found then raise exception 'Shop not found'; end if;
  if p_status=v_previous then raise exception 'This shop already has that status'; end if;
  if p_status='paused' and v_previous<>'published' then raise exception 'Only a published shop can be paused'; end if;
  if p_status='published' and v_previous<>'paused' then raise exception 'Only a paused shop can be restored'; end if;
  update public.shops set status=p_status,published_at=case when p_status='published' then coalesce(published_at,now()) else published_at end,updated_at=now() where id=p_shop_id;
  insert into public.admin_action_logs(admin_user_id,target_shop_id,action,reason,previous_status,new_status) values(auth.uid(),p_shop_id,case when p_status='paused' then 'shop_paused' else 'shop_restored' end,btrim(p_reason),v_previous,p_status);
  return jsonb_build_object('shop_name',v_shop_name,'previous_status',v_previous,'new_status',p_status);
end; $$;
revoke all on function public.admin_management_data() from public,anon;
grant execute on function public.admin_management_data() to authenticated;
revoke all on function public.admin_set_shop_status(uuid,text,text) from public,anon;
grant execute on function public.admin_set_shop_status(uuid,text,text) to authenticated;
