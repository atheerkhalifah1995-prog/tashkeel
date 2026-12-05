-- =========================================================
-- تشكيل · الصلاحيات (RLS) وحماية الأعمدة الحساسة
-- =========================================================

create or replace function public.is_admin() returns boolean
language sql stable security definer set search_path = public as $$
  select exists(select 1 from public.profiles where id = auth.uid() and role = 'admin')
$$;

create or replace function public.my_role() returns public.user_role
language sql stable security definer set search_path = public as $$
  select role from public.profiles where id = auth.uid()
$$;

-- الدوال الموثوقة (RPC) تفعّل هذا العلَم لتعديل الرصيد والمرحلة
create or replace function public.trusted() returns boolean
language sql stable set search_path = public as $$ select coalesce(current_setting('tashkeel.trusted', true), '') = 'on' $$;

-- يمنع المستخدم العادي من تعديل دوره أو رصيده أو مرحلته أو باقته بنفسه
create or replace function public.protect_profile_columns() returns trigger
language plpgsql set search_path = public as $$
begin
  if public.trusted() or public.is_admin() or auth.uid() is null then
    return new;
  end if;
  new.role       := old.role;
  new.credits    := old.credits;
  new.stage      := old.stage;
  new.package_id := old.package_id;
  new.trial_used := old.trial_used;
  new.email      := old.email;
  return new;
end $$;

drop trigger if exists trg_protect_profile on public.profiles;
create trigger trg_protect_profile before update on public.profiles
for each row execute function public.protect_profile_columns();

-- إنشاء الملف الشخصي تلقائياً عند التسجيل + تنبيه الإدارة بعميل محتمل جديد
create or replace function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
declare m jsonb := coalesce(new.raw_user_meta_data, '{}'::jsonb);
begin
  insert into public.profiles (id, email, full_name, country, native_language, level, timezone)
  values (new.id, new.email,
          coalesce(nullif(m->>'full_name',''), split_part(new.email,'@',1)),
          m->>'country', m->>'native_language',
          coalesce(nullif(m->>'level',''), 'مبتدئ'),
          coalesce(nullif(m->>'timezone',''), 'UTC'))
  on conflict (id) do nothing;

  insert into public.notifications (user_id, type, body, channels)
  select p.id, 'info',
         'عميل محتمل جديد: ' || coalesce(nullif(m->>'full_name',''), new.email) ||
         coalesce(' من ' || nullif(m->>'country',''), ''),
         '{in_app}'
  from public.profiles p where p.role = 'admin';
  return new;
end $$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created after insert on auth.users
for each row execute function public.handle_new_user();

-- ---------- تفعيل RLS ----------
alter table public.packages        enable row level security;
alter table public.profiles        enable row level security;
alter table public.teachers        enable row level security;
alter table public.availability    enable row level security;
alter table public.lessons         enable row level security;
alter table public.lesson_messages enable row level security;
alter table public.payments        enable row level security;
alter table public.notifications   enable row level security;
alter table public.crm_notes       enable row level security;

-- الباقات: قراءة للجميع، تعديل للإدارة
drop policy if exists packages_read  on public.packages;
drop policy if exists packages_admin on public.packages;
create policy packages_read  on public.packages for select to anon, authenticated using (true);
create policy packages_admin on public.packages for all to authenticated using (public.is_admin()) with check (public.is_admin());

-- الملفات الشخصية
drop policy if exists profiles_read   on public.profiles;
drop policy if exists profiles_update on public.profiles;
create policy profiles_read on public.profiles for select to authenticated using (
  id = auth.uid()
  or public.is_admin()
  or role = 'teacher'
  or exists (select 1 from public.lessons l
             where l.student_id = profiles.id and l.teacher_id = auth.uid())
);
create policy profiles_update on public.profiles for update to authenticated
  using (id = auth.uid() or public.is_admin())
  with check (id = auth.uid() or public.is_admin());

-- المعلمون والتوفر: قراءة للجميع (الصفحة التعريفية)، تعديل للمعلم نفسه أو الإدارة
drop policy if exists teachers_read   on public.teachers;
drop policy if exists teachers_write  on public.teachers;
create policy teachers_read  on public.teachers for select to anon, authenticated using (true);
create policy teachers_write on public.teachers for all to authenticated
  using (public.is_admin() or id = auth.uid()) with check (public.is_admin() or id = auth.uid());

drop policy if exists availability_read  on public.availability;
drop policy if exists availability_write on public.availability;
create policy availability_read  on public.availability for select to anon, authenticated using (true);
create policy availability_write on public.availability for all to authenticated
  using (teacher_id = auth.uid() or public.is_admin()) with check (teacher_id = auth.uid() or public.is_admin());

-- الدروس: الطالب والمعلم المعنيان والإدارة (الإنشاء والتعديل عبر الدوال فقط)
drop policy if exists lessons_read  on public.lessons;
drop policy if exists lessons_admin on public.lessons;
create policy lessons_read  on public.lessons for select to authenticated
  using (student_id = auth.uid() or teacher_id = auth.uid() or public.is_admin());
create policy lessons_admin on public.lessons for update to authenticated
  using (public.is_admin()) with check (public.is_admin());

-- محادثة الدرس: طرفا الدرس والإدارة
drop policy if exists messages_read  on public.lesson_messages;
drop policy if exists messages_write on public.lesson_messages;
create policy messages_read on public.lesson_messages for select to authenticated using (
  public.is_admin() or exists (select 1 from public.lessons l where l.id = lesson_id
                               and (l.student_id = auth.uid() or l.teacher_id = auth.uid())));
create policy messages_write on public.lesson_messages for insert to authenticated with check (
  sender_id = auth.uid() and exists (select 1 from public.lessons l where l.id = lesson_id
                               and (l.student_id = auth.uid() or l.teacher_id = auth.uid())));

-- المدفوعات: الطالب يرى مدفوعاته، والإدارة ترى الكل (الإنشاء عبر الدوال أو Webhook)
drop policy if exists payments_read on public.payments;
create policy payments_read on public.payments for select to authenticated
  using (student_id = auth.uid() or public.is_admin());

-- التنبيهات
drop policy if exists notifications_read   on public.notifications;
drop policy if exists notifications_update on public.notifications;
create policy notifications_read   on public.notifications for select to authenticated
  using (user_id = auth.uid() or public.is_admin());
create policy notifications_update on public.notifications for update to authenticated
  using (user_id = auth.uid()) with check (user_id = auth.uid());

-- ملاحظات CRM: الإدارة فقط
drop policy if exists crm_admin on public.crm_notes;
create policy crm_admin on public.crm_notes for all to authenticated
  using (public.is_admin()) with check (public.is_admin());
