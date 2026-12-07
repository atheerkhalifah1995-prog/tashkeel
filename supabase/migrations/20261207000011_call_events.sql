-- سجل تشخيص الاتصال في غرفة الدرس (يكتبه المشاركون فقط، ولا يقرؤه أحد من الواجهة)
create table if not exists public.call_events (
  id bigint generated always as identity primary key,
  at timestamptz not null default now(),
  user_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
  room text not null,
  session text not null,
  ev text not null,
  data jsonb not null default '{}'
);
create index if not exists call_events_room_at on public.call_events(room, at desc);
alter table public.call_events enable row level security;
revoke all on public.call_events from anon;
grant insert on public.call_events to authenticated;
create policy call_events_insert on public.call_events for insert to authenticated with check (user_id = auth.uid());
-- حذف السجلات الأقدم من 14 يوماً
select cron.schedule('call-events-cleanup','17 3 * * *',$$delete from public.call_events where at < now() - interval '14 days'$$);
