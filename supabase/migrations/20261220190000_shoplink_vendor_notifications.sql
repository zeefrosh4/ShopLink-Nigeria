-- ShopLink Nigeria: private vendor notifications and administrator announcements.
create table if not exists public.notifications (
  id uuid primary key default gen_random_uuid(),
  recipient_user_id uuid not null references auth.users(id) on delete cascade,
  created_by uuid references auth.users(id) on delete set null,
  title text not null check (length(btrim(title)) between 3 and 120),
  message text not null check (length(btrim(message)) between 3 and 2000),
  notification_type text not null default 'message'
    check (notification_type in ('message','announcement','reminder','maintenance')),
  link_url text,
  dedupe_key text,
  read_at timestamptz,
  created_at timestamptz not null default now(),
  constraint notifications_https_link check (
    link_url is null or link_url ~ '^https://'
  )
);

create index if not exists notifications_recipient_created_idx
  on public.notifications (recipient_user_id, created_at desc);
create index if not exists notifications_unread_idx
  on public.notifications (recipient_user_id, created_at desc)
  where read_at is null;
create index if not exists notifications_dedupe_idx
  on public.notifications (recipient_user_id, dedupe_key, created_at desc)
  where dedupe_key is not null;

alter table public.notifications enable row level security;
revoke all on table public.notifications from public, anon, authenticated;
grant select on table public.notifications to authenticated;
grant update (read_at) on table public.notifications to authenticated;

drop policy if exists "Vendors can read their own notifications" on public.notifications;
create policy "Vendors can read their own notifications"
  on public.notifications for select to authenticated
  using ((select auth.uid()) = recipient_user_id);

drop policy if exists "Vendors can mark their own notifications read" on public.notifications;
create policy "Vendors can mark their own notifications read"
  on public.notifications for update to authenticated
  using ((select auth.uid()) = recipient_user_id)
  with check ((select auth.uid()) = recipient_user_id);

create or replace function public.admin_send_notification(
  p_target_mode text,
  p_user_ids uuid[],
  p_title text,
  p_message text,
  p_type text default 'message',
  p_link_url text default null
) returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare inserted_count integer;
begin
  if auth.uid() is null or not exists (
    select 1 from public.admin_users au where au.user_id = auth.uid()
  ) then
    raise exception 'Not authorized to send ShopLink notifications' using errcode = '42501';
  end if;
  if p_target_mode not in ('all','selected') then
    raise exception 'Choose all vendors or selected vendors';
  end if;
  if p_target_mode = 'selected' and coalesce(cardinality(p_user_ids),0) = 0 then
    raise exception 'Select at least one vendor';
  end if;
  if p_title is null or length(btrim(p_title)) not between 3 and 120 then
    raise exception 'Title must be between 3 and 120 characters';
  end if;
  if p_message is null or length(btrim(p_message)) not between 3 and 2000 then
    raise exception 'Message must be between 3 and 2000 characters';
  end if;
  if p_type not in ('message','announcement','reminder','maintenance') then
    raise exception 'Invalid notification type';
  end if;
  if p_link_url is not null and p_link_url !~ '^https://' then
    raise exception 'Links must use HTTPS';
  end if;

  if p_target_mode = 'all' then
    insert into public.notifications(recipient_user_id,created_by,title,message,notification_type,link_url)
    select u.id, auth.uid(), btrim(p_title), btrim(p_message), p_type, nullif(btrim(p_link_url),'')
    from auth.users u;
  else
    insert into public.notifications(recipient_user_id,created_by,title,message,notification_type,link_url)
    select distinct u.id, auth.uid(), btrim(p_title), btrim(p_message), p_type, nullif(btrim(p_link_url),'')
    from auth.users u
    where u.id = any(p_user_ids);
  end if;
  get diagnostics inserted_count = row_count;
  return jsonb_build_object('sent_count',inserted_count);
end;
$$;

create or replace function public.admin_send_draft_shop_reminders()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare inserted_count integer;
begin
  if auth.uid() is null or not exists (
    select 1 from public.admin_users au where au.user_id = auth.uid()
  ) then
    raise exception 'Not authorized to send ShopLink reminders' using errcode = '42501';
  end if;

  insert into public.notifications(
    recipient_user_id,created_by,title,message,notification_type,link_url,dedupe_key
  )
  select s.owner_id,auth.uid(),
    'Your ShopLink store is still a draft',
    'You have started setting up ' || coalesce(nullif(btrim(s.name),''),'your shop') ||
    ', but customers cannot see it yet. Return to your vendor workspace to review your shop details and publish it when you are ready.',
    'reminder','https://shoplink-nigeria.pages.dev/dashboard.html',
    'draft-shop-reminder:' || s.id::text
  from public.shops s
  where s.status = 'draft'
    and not exists (
      select 1 from public.notifications n
      where n.recipient_user_id = s.owner_id
        and n.dedupe_key = 'draft-shop-reminder:' || s.id::text
        and n.created_at > now() - interval '14 days'
    );
  get diagnostics inserted_count = row_count;
  return jsonb_build_object('sent_count',inserted_count);
end;
$$;

create or replace function public.admin_notifications_data()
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
    raise exception 'Not authorized to view ShopLink notification management' using errcode = '42501';
  end if;

  select jsonb_build_object(
    'vendors', coalesce((
      select jsonb_agg(jsonb_build_object(
        'user_id',u.id,
        'display_name',coalesce(p.display_name,'Vendor'),
        'email',u.email,
        'shop_name',s.name,
        'shop_status',s.status
      ) order by u.created_at desc)
      from auth.users u
      left join public.profiles p on p.id=u.id
      left join lateral (
        select name,status from public.shops where owner_id=u.id order by created_at desc limit 1
      ) s on true
    ),'[]'::jsonb),
    'recent_notifications', coalesce((
      select jsonb_agg(jsonb_build_object(
        'title',n.title,
        'notification_type',n.notification_type,
        'created_at',n.created_at,
        'read_at',n.read_at,
        'recipient_name',coalesce(p.display_name,'Vendor'),
        'recipient_email',u.email
      ) order by n.created_at desc)
      from (select * from public.notifications order by created_at desc limit 30) n
      join auth.users u on u.id=n.recipient_user_id
      left join public.profiles p on p.id=u.id
    ),'[]'::jsonb)
  ) into result;
  return result;
end;
$$;

revoke all on function public.admin_send_notification(text,uuid[],text,text,text,text) from public,anon;
grant execute on function public.admin_send_notification(text,uuid[],text,text,text,text) to authenticated;
revoke all on function public.admin_send_draft_shop_reminders() from public,anon;
grant execute on function public.admin_send_draft_shop_reminders() to authenticated;
revoke all on function public.admin_notifications_data() from public,anon;
grant execute on function public.admin_notifications_data() to authenticated;
