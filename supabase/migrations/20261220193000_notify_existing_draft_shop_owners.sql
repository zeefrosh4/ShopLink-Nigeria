-- Give existing draft-shop owners their first in-app setup reminder.
insert into public.shoplink_notifications
  (recipient_user_id,title,message,action_url,category)
select distinct
  s.owner_id,
  'Your shop is still waiting to be published',
  'You have started setting up your ShopLink store, but customers cannot see it until you publish it. Sign in to complete your shop details and publish when you are ready. If you need help, contact ShopLink support.',
  '/dashboard.html#shopForm',
  'shop_reminder'
from public.shops s
where s.status='draft'
  and not exists (
    select 1 from public.shoplink_notifications n
    where n.recipient_user_id=s.owner_id
      and n.category='shop_reminder'
      and n.title='Your shop is still waiting to be published'
  );
