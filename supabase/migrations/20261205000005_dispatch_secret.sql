-- استدعاء دالة الإرسال من pg_cron بسرّ عشوائي محفوظ في Vault (بدون الحاجة لمفتاح service_role)
-- ⚠️ عند النشر على مشروع آخر: غيّر رابط project_url أدناه
do $$ begin
  if not exists (select 1 from vault.secrets where name = 'dispatch_secret') then
    perform vault.create_secret(encode(extensions.gen_random_bytes(24), 'hex'), 'dispatch_secret');
  end if;
  if not exists (select 1 from vault.secrets where name = 'project_url') then
    perform vault.create_secret('https://wirgjwkfyqggjfqulfhv.supabase.co', 'project_url');
  end if;
end $$;

create or replace function public.check_dispatch_secret(p text) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from vault.decrypted_secrets where name = 'dispatch_secret' and decrypted_secret = p)
$$;
revoke execute on function public.check_dispatch_secret(text) from public, anon, authenticated;
grant execute on function public.check_dispatch_secret(text) to service_role;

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
                where (email_sent_at is null and 'email' = any(channels))
                   or (whatsapp_sent_at is null and 'whatsapp' = any(channels)));
$$);
