-- ShopLink Nigeria: private vendor notifications and admin announcements
create table public.shoplink_notifications (
  id uuid primary key default gen_random_uuid(),
  recipient_user_id uuid not null references auth.users(id) on delete cascade,
  title text not null check (char_length(trim(title)) between 3 and 120),
  message text not null check (char_length(trim(message)) between 3 and 1200),
  action_url text,
  category text not null default 'general'
    check (category in ('general','announcement','shop_reminder','shop_update','maintenance')),
  created_by uuid references auth.users(id) on delete set null,
  read_at timestamptz,
  created_at timestamptz not null default now(),
  constraint shoplink_notifications_action_url_safe
    check (action_url is null or action_url ~ '^(/[A-Za-z0-9._/?=&%-]*)$')
);

create index shoplink_notifications_recipient_created_idx
  on public.shoplink_notifications(recipient_user_id, created_at desc);
create index shoplink_notifications_unread_idx
  on public.shoplink_notifications(recipient_user_id, created_at desc)
  where read_at is null;

alter table public.shoplink_notifications enable row level security;
revoke all on public.shoplink_notifications from anon, authenticated;
grant select on public.shoplink_notifications to authenticated;

create policy "Vendors can read their own notifications"
  on public.shoplink_notifications for select to authenticated
  using ((select auth.uid()) = recipient_user_id);

create or replace function public.mark_shoplink_notifications_read(p_notification_id uuid default null)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  changed_count integer;
begin
  if auth.uid() is null then
    raise exception 'Sign-in required' using errcode = '42501';
  end if;

  update public.shoplink_notifications
     set read_at = now()
   where recipient_user_id = auth.uid()
     and read_at is null
     and (p_notification_id is null or id = p_notification_id);

  get diagnostics changed_count = row_count;
  return changed_count;
end;
$$;

revoke all on function public.mark_shoplink_notifications_read(uuid) from public, anon;
grant execute on function public.mark_shoplink_notifications_read(uuid) to authenticated;

create or replace function public.admin_send_shoplink_notification(
  p_audience text,
  p_recipient_user_id uuid,
  p_title text,
  p_message text,
  p_action_url text default null,
  p_category text default 'general'
)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  sent_count integer := 0;
begin
  if auth.uid() is null or not exists (
    select 1 from public.admin_users au where au.user_id = auth.uid()
  ) then
    raise exception 'Not authorized to send ShopLink notifications' using errcode = '42501';
  end if;

  if p_audience not in ('single','all','draft_shops') then
    raise exception 'Choose a valid notification audience';
  end if;
  if p_title is null or char_length(trim(p_title)) not between 3 and 120 then
    raise exception 'Title must be between 3 and 120 characters';
  end if;
  if p_message is null or char_length(trim(p_message)) not between 3 and 1200 then
    raise exception 'Message must be between 3 and 1200 characters';
  end if;
  if p_category not in ('general','announcement','shop_reminder','shop_update','maintenance') then
    raise exception 'Choose a valid notification category';
  end if;
  if p_action_url is not null and p_action_url !~ '^(/[A-Za-z0-9._/?=&%-]*)$' then
    raise exception 'Action link must be a relative ShopLink page path';
  end if;

  if p_audience = 'single' then
    if p_recipient_user_id is null or not exists (
      select 1 from auth.users u where u.id = p_recipient_user_id
    ) then
      raise exception 'Select a valid vendor';
    end if;
    insert into public.shoplink_notifications
      (recipient_user_id,title,message,action_url,category,created_by)
    values
      (p_recipient_user_id,trim(p_title),trim(p_message),p_action_url,p_category,auth.uid());
    sent_count := 1;
  elsif p_audience = 'all' then
    insert into public.shoplink_notifications
      (recipient_user_id,title,message,action_url,category,created_by)
    select u.id,trim(p_title),trim(p_message),p_action_url,p_category,auth.uid()
      from auth.users u
     where coalesce((u.raw_app_meta_data->>'provider'),'') <> 'anonymous';
    get diagnostics sent_count = row_count;
  else
    insert into public.shoplink_notifications
      (recipient_user_id,title,message,action_url,category,created_by)
    select distinct s.owner_id,trim(p_title),trim(p_message),p_action_url,p_category,auth.uid()
      from public.shops s
     where s.status = 'draft';
    get diagnostics sent_count = row_count;
  end if;

  return sent_count;
end;
$$;

revoke all on function public.admin_send_shoplink_notification(text,uuid,text,text,text,text) from public, anon;
grant execute on function public.admin_send_shoplink_notification(text,uuid,text,text,text,text) to authenticated;

create or replace function public.admin_shoplink_notifications_data()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare result jsonb;
begin
  if auth.uid() is null or not exists (
    select 1 from public.admin_users au where au.user_id = auth.uid()
  ) then
    raise exception 'Not authorized to view ShopLink notifications' using errcode = '42501';
  end if;

  select jsonb_build_object(
    'vendors', coalesce((
      select jsonb_agg(jsonb_build_object(
        'user_id',u.id,
        'display_name',coalesce(p.display_name,'Vendor'),
        'email',u.email,
        'shop_name',s.name,
        'shop_status',s.status
      ) order by coalesce(p.display_name,'Vendor'),u.created_at desc)
      from auth.users u
      left join public.profiles p on p.id=u.id
      left join lateral (
        select sh.name,sh.status from public.shops sh
         where sh.owner_id=u.id order by sh.created_at desc limit 1
      ) s on true
    ),'[]'::jsonb),
    'notifications', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id',n.id,
        'title',n.title,
        'message',n.message,
        'category',n.category,
        'created_at',n.created_at,
        'read_at',n.read_at,
        'recipient_name',coalesce(p.display_name,'Vendor'),
        'recipient_email',u.email
      ) order by n.created_at desc)
      from (
        select * from public.shoplink_notifications
         order by created_at desc limit 60
      ) n
      join auth.users u on u.id=n.recipient_user_id
      left join public.profiles p on p.id=u.id
    ),'[]'::jsonb)
  ) into result;
  return result;
end;
$$;

revoke all on function public.admin_shoplink_notifications_data() from public, anon;
grant execute on function public.admin_shoplink_notifications_data() to authenticated;

create or replace function public.notify_vendor_when_shop_is_drafted()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.status = 'draft' then
    insert into public.shoplink_notifications
      (recipient_user_id,title,message,action_url,category)
    values (
      new.owner_id,
      'Your shop is saved as a draft',
      'Your shop setup has started, but customers cannot see it yet. Complete your shop details and publish when you are ready.',
      '/dashboard.html#shopForm',
      'shop_reminder'
    );
  end if;
  return new;
end;
$$;

drop trigger if exists shoplink_notify_new_draft_shop on public.shops;
create trigger shoplink_notify_new_draft_shop
after insert on public.shops
for each row execute function public.notify_vendor_when_shop_is_drafted();

revoke all on function public.notify_vendor_when_shop_is_drafted() from public, anon, authenticated;
