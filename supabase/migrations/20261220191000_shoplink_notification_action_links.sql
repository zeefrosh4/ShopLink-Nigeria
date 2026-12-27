-- Permit safe in-page anchors in internal notification links.
alter table public.shoplink_notifications
  drop constraint if exists shoplink_notifications_action_url_safe;
alter table public.shoplink_notifications
  add constraint shoplink_notifications_action_url_safe
  check (action_url is null or action_url ~ '^(/[A-Za-z0-9._/?=&%#-]*)$');
