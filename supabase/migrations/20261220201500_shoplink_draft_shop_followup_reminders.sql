-- Scheduled follow-up reminders for shops that remain unpublished.
-- Existing draft shops start their follow-up clock when this migration is enabled.
-- New draft shops start their clock at creation; publishing cancels future reminders.

create extension if not exists pg_cron;

create schema if not exists private;
revoke all on schema private from public, anon, authenticated;

create table if not exists private.shop_draft_reminder_state (
  shop_id uuid primary key references public.shops(id) on delete cascade,
  owner_id uuid not null,
  schedule_started_at timestamptz not null default now(),
  last_stage smallint not null default 0 check (last_stage between 0 and 3),
  cancelled_at timestamptz,
  updated_at timestamptz not null default now()
);

alter table private.shop_draft_reminder_state enable row level security;
revoke all on private.shop_draft_reminder_state from public, anon, authenticated;

insert into private.shop_draft_reminder_state (shop_id, owner_id, schedule_started_at)
select id, owner_id, now()
from public.shops
where status = 'draft'
on conflict (shop_id) do nothing;

create or replace function private.process_shop_draft_reminders()
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  reminder record;
  next_stage smallint;
  sent_count integer := 0;
  reminder_title text;
  reminder_message text;
begin
  for reminder in
    select state.shop_id, state.owner_id, state.schedule_started_at, state.last_stage,
           shop.name as shop_name, shop.status
    from private.shop_draft_reminder_state state
    join public.shops shop on shop.id = state.shop_id
    where state.cancelled_at is null
      and shop.status = 'draft'
    order by state.schedule_started_at
    for update of state skip locked
  loop
    next_stage := null;

    if reminder.last_stage = 0
       and now() >= reminder.schedule_started_at + interval '24 hours' then
      next_stage := 1;
    elsif reminder.last_stage = 1
       and now() >= reminder.schedule_started_at + interval '3 days' then
      next_stage := 2;
    elsif reminder.last_stage = 2
       and now() >= reminder.schedule_started_at + interval '7 days' then
      next_stage := 3;
    end if;

    if next_stage is null then
      continue;
    end if;

    if next_stage = 1 then
      reminder_title := 'Your shop is still waiting to be published';
      reminder_message := 'Your ShopLink shop, ' || reminder.shop_name ||
        ', is still in draft. Complete your shop details and publish when you are ready. Customers cannot view it until it is published.';
    elsif next_stage = 2 then
      reminder_title := 'A quick reminder to publish your shop';
      reminder_message := 'Your shop, ' || reminder.shop_name ||
        ', is still in draft after 3 days. Complete any missing details and publish it when you are ready. If you need help, contact ShopLink support.';
    else
      reminder_title := 'Your shop is still unpublished';
      reminder_message := 'It has been 7 days since you saved ' || reminder.shop_name ||
        ' as a draft. Customers still cannot see your shop. Visit your vendor workspace when you are ready to finish and publish it.';
    end if;

    insert into public.shoplink_notifications
      (recipient_user_id, title, message, action_url, category)
    values
      (reminder.owner_id, reminder_title, reminder_message,
       '/dashboard.html#shopForm', 'shop_reminder');

    update private.shop_draft_reminder_state
    set last_stage = next_stage, updated_at = now()
    where shop_id = reminder.shop_id;

    sent_count := sent_count + 1;
  end loop;

  return sent_count;
end;
$$;

revoke all on function private.process_shop_draft_reminders() from public, anon, authenticated;

create or replace function private.cancel_shop_draft_reminders_on_publish()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.status = 'published' and old.status is distinct from 'published' then
    update private.shop_draft_reminder_state
    set cancelled_at = now(), updated_at = now()
    where shop_id = new.id and cancelled_at is null;
  end if;
  return new;
end;
$$;

revoke all on function private.cancel_shop_draft_reminders_on_publish() from public, anon, authenticated;

drop trigger if exists shoplink_cancel_draft_reminders_on_publish on public.shops;
create trigger shoplink_cancel_draft_reminders_on_publish
after update of status on public.shops
for each row
execute function private.cancel_shop_draft_reminders_on_publish();

create or replace function private.start_shop_draft_reminder_schedule()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.status = 'draft' then
    insert into private.shop_draft_reminder_state
      (shop_id, owner_id, schedule_started_at)
    values (new.id, new.owner_id, coalesce(new.created_at, now()))
    on conflict (shop_id) do nothing;
  end if;
  return new;
end;
$$;

revoke all on function private.start_shop_draft_reminder_schedule() from public, anon, authenticated;

drop trigger if exists shoplink_start_draft_reminder_schedule on public.shops;
create trigger shoplink_start_draft_reminder_schedule
after insert on public.shops
for each row
execute function private.start_shop_draft_reminder_schedule();

select cron.unschedule(jobid)
from cron.job
where jobname = 'shoplink-draft-shop-reminders';

select cron.schedule(
  'shoplink-draft-shop-reminders',
  '*/15 * * * *',
  $$select private.process_shop_draft_reminders();$$
);
