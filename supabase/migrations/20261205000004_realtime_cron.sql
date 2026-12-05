-- =========================================================
-- تشكيل · Realtime والمهام المجدولة
-- =========================================================

-- بث التغييرات الحية للتنبيهات والدروس (تحترم RLS)
do $$ begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    begin alter publication supabase_realtime add table public.notifications; exception when duplicate_object then null; end;
    begin alter publication supabase_realtime add table public.lessons;       exception when duplicate_object then null; end;
  end if;
end $$;

-- pg_cron: التذكيرات كل دقيقة
create extension if not exists pg_cron;
create extension if not exists pg_net with schema extensions;

do $$ begin
  perform cron.unschedule(jobid) from cron.job where jobname in ('tashkeel-reminders','tashkeel-dispatch');
end $$;

select cron.schedule('tashkeel-reminders', '* * * * *', $$ select public.process_reminders(); $$);

-- إرسال البريد وواتساب عبر Edge Function كل دقيقة.
-- قبل التفعيل، احفظ سرّين في Vault (مرة واحدة من SQL Editor):
--   select vault.create_secret('https://<PROJECT_REF>.supabase.co', 'project_url');
--   select vault.create_secret('<SERVICE_ROLE_KEY>', 'service_role_key');
select cron.schedule('tashkeel-dispatch', '* * * * *', $$
  select net.http_post(
    url     := (select decrypted_secret from vault.decrypted_secrets where name = 'project_url') || '/functions/v1/dispatch-notifications',
    headers := jsonb_build_object(
                 'Content-Type','application/json',
                 'Authorization','Bearer ' || (select decrypted_secret from vault.decrypted_secrets where name = 'service_role_key')),
    body    := '{}'::jsonb)
  where exists (select 1 from vault.decrypted_secrets where name = 'project_url');
$$);
