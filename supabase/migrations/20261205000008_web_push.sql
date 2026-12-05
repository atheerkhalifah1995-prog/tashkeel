-- =========================================================
-- تشكيل · إشعارات الهاتف (Web Push) والإرسال الفوري
-- مفاتيح VAPID تُحفظ في Vault (لا تُكتب في المستودع):
--   select vault.create_secret('<VAPID_PUBLIC>',  'vapid_public');
--   select vault.create_secret('<VAPID_PRIVATE>', 'vapid_private');
--   select vault.create_secret('mailto:you@example.com', 'vapid_subject');
-- =========================================================

create table if not exists public.push_subscriptions (
  id          bigint generated always as identity primary key,
  user_id     uuid not null references public.profiles(id) on delete cascade,
  endpoint    text not null unique,
  p256dh      text not null,
  auth        text not null,
  user_agent  text,
  created_at  timestamptz not null default now(),
  last_used_at timestamptz
);
create index if not exists push_subscriptions_user_idx on public.push_subscriptions(user_id);
alter table public.push_subscriptions enable row level security;
drop policy if exists push_own on public.push_subscriptions;
create policy push_own on public.push_subscriptions for all to authenticated
  using (user_id = auth.uid()) with check (user_id = auth.uid());

alter table public.notifications add column if not exists push_sent_at timestamptz;
create index if not exists notifications_pending_push_idx on public.notifications(created_at) where push_sent_at is null;

insert into public.app_settings(key, value) values ('app_url', '"https://atheerkhalifah1995-prog.github.io/tashkeel/"')
on conflict (key) do nothing;

-- إعدادات الإرسال للدالة فقط (service_role)
create or replace function public.get_push_config()
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'public',  (select decrypted_secret from vault.decrypted_secrets where name = 'vapid_public'),
    'private', (select decrypted_secret from vault.decrypted_secrets where name = 'vapid_private'),
    'subject', coalesce((select decrypted_secret from vault.decrypted_secrets where name = 'vapid_subject'), 'mailto:admin@tashkeel.app'),
    'app_url', (select value #>> '{}' from public.app_settings where key = 'app_url'))
$$;
revoke execute on function public.get_push_config() from public, anon, authenticated;
grant execute on function public.get_push_config() to service_role;

-- حجز دفعة تنبيهات لقناة معيّنة ذرّياً (يمنع الإرسال المكرر عند تشغيل متزامن)
create or replace function public.claim_notifications(p_channel text, p_limit int default 50)
returns table (id uuid, user_id uuid, body text, type text, lesson_id uuid, full_name text, email text, phone text, role public.user_role, room text)
language plpgsql security definer set search_path = public as $$
begin
  return query
  with c as (
    select n.id from public.notifications n
    where n.created_at > now() - interval '1 day'
      and case p_channel
            when 'push'     then n.push_sent_at is null
            when 'email'    then n.email_sent_at is null and 'email' = any(n.channels)
            when 'whatsapp' then n.whatsapp_sent_at is null and 'whatsapp' = any(n.channels)
            else false end
    order by n.created_at
    limit greatest(1, least(p_limit, 200))
    for update skip locked
  ), u as (
    update public.notifications n set
      push_sent_at     = case when p_channel = 'push'     then now() else n.push_sent_at end,
      email_sent_at    = case when p_channel = 'email'    then now() else n.email_sent_at end,
      whatsapp_sent_at = case when p_channel = 'whatsapp' then now() else n.whatsapp_sent_at end
    from c where n.id = c.id
    returning n.id, n.user_id, n.body, n.type, n.lesson_id
  )
  select u.id, u.user_id, u.body, u.type, u.lesson_id, p.full_name, p.email, p.phone, p.role, l.room
  from u join public.profiles p on p.id = u.user_id
  left join public.lessons l on l.id = u.lesson_id;
end $$;
revoke execute on function public.claim_notifications(text,int) from public, anon, authenticated;
grant execute on function public.claim_notifications(text,int) to service_role;

-- إعادة قناة لم يُرسَل عليها (لإعادة المحاولة لاحقاً)
create or replace function public.unclaim_notification(p_id uuid, p_channel text)
returns void language sql security definer set search_path = public as $$
  update public.notifications set
    email_sent_at    = case when p_channel = 'email'    then null else email_sent_at end,
    whatsapp_sent_at = case when p_channel = 'whatsapp' then null else whatsapp_sent_at end
  where id = p_id
$$;
revoke execute on function public.unclaim_notification(uuid,text) from public, anon, authenticated;
grant execute on function public.unclaim_notification(uuid,text) to service_role;

-- استدعاء دالة الإرسال فوراً عند إنشاء تنبيه (غير متزامن عبر pg_net)
create or replace function public.kick_dispatch() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  perform net.http_post(
    url     := (select decrypted_secret from vault.decrypted_secrets where name = 'project_url') || '/functions/v1/dispatch-notifications',
    headers := jsonb_build_object('Content-Type','application/json',
                 'x-dispatch-secret', (select decrypted_secret from vault.decrypted_secrets where name = 'dispatch_secret')),
    body    := '{}'::jsonb);
  return null;
exception when others then
  return null;  -- لا نُفشل إنشاء التنبيه أبداً؛ cron يلتقط ما فات
end $$;
revoke execute on function public.kick_dispatch() from public, anon, authenticated;

drop trigger if exists trg_kick_dispatch on public.notifications;
create trigger trg_kick_dispatch after insert on public.notifications
for each statement execute function public.kick_dispatch();

-- cron احتياطي كل دقيقة لما لم يُرسل
do $$ begin
  perform cron.unschedule(jobid) from cron.job where jobname = 'tashkeel-dispatch';
end $$;
select cron.schedule('tashkeel-dispatch', '* * * * *', $$
  select net.http_post(
    url     := (select decrypted_secret from vault.decrypted_secrets where name = 'project_url') || '/functions/v1/dispatch-notifications',
    headers := jsonb_build_object('Content-Type','application/json',
                 'x-dispatch-secret', (select decrypted_secret from vault.decrypted_secrets where name = 'dispatch_secret')),
    body    := '{}'::jsonb)
  where exists (select 1 from public.notifications
                where created_at > now() - interval '1 day'
                  and (push_sent_at is null
                       or (email_sent_at is null and 'email' = any(channels))
                       or (whatsapp_sent_at is null and 'whatsapp' = any(channels))));
$$);
