-- Treat missing audience/category values as invalid rather than falling through.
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
declare sent_count integer := 0;
begin
  if auth.uid() is null or not exists (
    select 1 from public.admin_users au where au.user_id = auth.uid()
  ) then
    raise exception 'Not authorized to send ShopLink notifications' using errcode = '42501';
  end if;
  if p_audience is null or p_audience not in ('single','all','draft_shops') then
    raise exception 'Choose a valid notification audience';
  end if;
  if p_title is null or char_length(trim(p_title)) not between 3 and 120 then
    raise exception 'Title must be between 3 and 120 characters';
  end if;
  if p_message is null or char_length(trim(p_message)) not between 3 and 1200 then
    raise exception 'Message must be between 3 and 1200 characters';
  end if;
  if p_category is null or p_category not in ('general','announcement','shop_reminder','shop_update','maintenance') then
    raise exception 'Choose a valid notification category';
  end if;
  if p_action_url is not null and p_action_url !~ '^(/[A-Za-z0-9._/?=&%#-]*)$' then
    raise exception 'Action link must be a relative ShopLink page path';
  end if;

  if p_audience = 'single' then
    if p_recipient_user_id is null or not exists (
      select 1 from auth.users u where u.id = p_recipient_user_id
    ) then
      raise exception 'Select a valid vendor';
    end if;
    insert into public.shoplink_notifications(recipient_user_id,title,message,action_url,category,created_by)
    values(p_recipient_user_id,trim(p_title),trim(p_message),p_action_url,p_category,auth.uid());
    sent_count := 1;
  elsif p_audience = 'all' then
    insert into public.shoplink_notifications(recipient_user_id,title,message,action_url,category,created_by)
    select u.id,trim(p_title),trim(p_message),p_action_url,p_category,auth.uid()
    from auth.users u
    where coalesce((u.raw_app_meta_data->>'provider'),'') <> 'anonymous';
    get diagnostics sent_count = row_count;
  else
    insert into public.shoplink_notifications(recipient_user_id,title,message,action_url,category,created_by)
    select distinct s.owner_id,trim(p_title),trim(p_message),p_action_url,p_category,auth.uid()
    from public.shops s where s.status = 'draft';
    get diagnostics sent_count = row_count;
  end if;
  return sent_count;
end;
$$;
revoke all on function public.admin_send_shoplink_notification(text,uuid,text,text,text,text) from public, anon;
grant execute on function public.admin_send_shoplink_notification(text,uuid,text,text,text,text) to authenticated;
