-- =========================================================
-- تشكيل · منطق الأعمال (RPC)
-- كل الدوال SECURITY DEFINER وتتحقق من هوية المستدعي بنفسها
-- =========================================================

create or replace function public.notify(p_user uuid, p_type text, p_body text, p_channels text[], p_lesson uuid default null)
returns void language sql security definer set search_path = public as $$
  insert into public.notifications(user_id, type, body, channels, lesson_id)
  values (p_user, p_type, p_body, p_channels, p_lesson)
$$;
revoke execute on function public.notify(uuid,text,text,text[],uuid) from public, anon, authenticated;

-- تنسيق موعد بالعربية بتوقيت مستخدم معيّن، مثل: الأحد 7 ديسمبر · 18:00
create or replace function public.fmt_time(p_ts timestamptz, p_tz text) returns text
language sql stable set search_path = public as $$
  select (array['الأحد','الاثنين','الثلاثاء','الأربعاء','الخميس','الجمعة','السبت'])[extract(dow from p_ts at time zone p_tz)::int + 1]
      || ' ' || extract(day from p_ts at time zone p_tz)::int || ' '
      || (array['يناير','فبراير','مارس','أبريل','مايو','يونيو','يوليو','أغسطس','سبتمبر','أكتوبر','نوفمبر','ديسمبر'])[extract(month from p_ts at time zone p_tz)::int]
      || ' · ' || to_char(p_ts at time zone p_tz, 'HH24:MI')
$$;

-- قائمة المعلمين للصفحة التعريفية (متاحة للزوار)
create or replace function public.list_teachers()
returns table (id uuid, full_name text, specialty text, languages text, bio text, rating numeric,
               color text, photo_key text, photo_url text, active boolean, timezone text)
language sql stable security definer set search_path = public as $$
  select t.id, p.full_name, t.specialty, t.languages, t.bio, t.rating, t.color, t.photo_key, t.photo_url, t.active, p.timezone
  from public.teachers t join public.profiles p on p.id = t.id
  order by t.created_at
$$;
grant execute on function public.list_teachers() to anon, authenticated;

-- المواعيد المتاحة لمعلم خلال الأيام القادمة (تُعاد بتوقيت UTC وتعرضها الواجهة بتوقيت الطالب)
create or replace function public.available_slots(p_teacher uuid, p_days int default 14)
returns setof timestamptz language sql stable security definer set search_path = public as $$
  with tz as (select coalesce(p.timezone,'UTC') z from public.profiles p where p.id = p_teacher),
  days as (
    select (date_trunc('day', now() at time zone (select z from tz)) + make_interval(days => g))::timestamp d
    from generate_series(0, least(greatest(p_days,1),30)) g
  ),
  cand as (
    select (d + make_interval(hours => a.hour)) at time zone (select z from tz) as s
    from days join public.availability a
      on a.teacher_id = p_teacher and a.dow = extract(dow from d)::int
  )
  select s from cand
  where s > now() + interval '5 minutes'
    and s < now() + make_interval(days => least(greatest(p_days,1),30))
    and exists (select 1 from public.teachers t where t.id = p_teacher and t.active)
    and not exists (select 1 from public.lessons l
                    where l.teacher_id = p_teacher and l.status <> 'cancelled'
                      and l.start_at < s + interval '50 minutes'
                      and l.start_at + make_interval(mins => l.duration_min) > s)
  order by s
$$;
grant execute on function public.available_slots(uuid,int) to authenticated;

-- حجز درس
create or replace function public.book_lesson(p_teacher uuid, p_start timestamptz)
returns public.lessons language plpgsql security definer set search_path = public as $$
declare
  me public.profiles; t record; l public.lessons;
begin
  select * into me from public.profiles where id = auth.uid() for update;
  if me.id is null or me.role <> 'student' then raise exception 'not_student'; end if;
  if me.credits < 1 then raise exception 'no_credits'; end if;
  if not exists (select 1 from public.available_slots(p_teacher, 30) s where s = p_start) then
    raise exception 'slot_unavailable';
  end if;
  if exists (select 1 from public.lessons where student_id = me.id and status <> 'cancelled'
             and start_at < p_start + interval '50 minutes' and start_at + make_interval(mins => duration_min) > p_start) then
    raise exception 'student_busy';
  end if;

  perform set_config('tashkeel.trusted','on',true);
  begin
    insert into public.lessons(student_id, teacher_id, start_at) values (me.id, p_teacher, p_start) returning * into l;
  exception when unique_violation then
    raise exception 'slot_taken';
  end;
  update public.profiles set credits = credits - 1 where id = me.id;

  select p.full_name, p.timezone into t from public.profiles p where p.id = p_teacher;
  perform public.notify(me.id, 'confirm', 'تم تأكيد درسك مع ' || t.full_name || ' يوم ' || public.fmt_time(p_start, me.timezone), '{in_app,email}', l.id);
  perform public.notify(p_teacher, 'confirm', 'حجز جديد: ' || me.full_name || ' يوم ' || public.fmt_time(p_start, t.timezone), '{in_app,email}', l.id);
  return l;
end $$;
grant execute on function public.book_lesson(uuid,timestamptz) to authenticated;

-- إلغاء درس (يُعاد الرصيد إذا كان الإلغاء قبل 12 ساعة أو من الإدارة)
create or replace function public.cancel_lesson(p_lesson uuid)
returns boolean language plpgsql security definer set search_path = public as $$
declare l public.lessons; refund boolean; sname text; tname text; stz text; ttz text;
begin
  select * into l from public.lessons where id = p_lesson for update;
  if l.id is null then raise exception 'not_found'; end if;
  if not (public.is_admin() or auth.uid() in (l.student_id, l.teacher_id)) then raise exception 'forbidden'; end if;
  if l.status <> 'scheduled' or l.start_at <= now() then raise exception 'not_cancellable'; end if;

  refund := public.is_admin() or auth.uid() = l.teacher_id or l.start_at - now() >= interval '12 hours';
  perform set_config('tashkeel.trusted','on',true);
  update public.lessons set status = 'cancelled', cancelled_by = auth.uid(), cancelled_at = now() where id = l.id;
  if refund then update public.profiles set credits = credits + 1 where id = l.student_id; end if;

  select full_name, timezone into sname, stz from public.profiles where id = l.student_id;
  select full_name, timezone into tname, ttz from public.profiles where id = l.teacher_id;
  perform public.notify(l.student_id, 'cancel', 'أُلغي درس ' || public.fmt_time(l.start_at, stz) || ' مع ' || tname ||
          case when refund then '، وأُعيد الدرس إلى رصيدك' else '' end, '{in_app,email}', l.id);
  perform public.notify(l.teacher_id, 'cancel', 'أُلغي درس ' || public.fmt_time(l.start_at, ttz) || ' مع ' || sname, '{in_app,email}', l.id);
  return refund;
end $$;
grant execute on function public.cancel_lesson(uuid) to authenticated;

-- الدخول إلى الغرفة: يتحقق من أن المستدعي طرف في الدرس ومن نافذة الوقت
create or replace function public.join_lesson(p_lesson uuid)
returns text language plpgsql security definer set search_path = public as $$
declare l public.lessons;
begin
  select * into l from public.lessons where id = p_lesson;
  if l.id is null then raise exception 'not_found'; end if;
  if auth.uid() not in (l.student_id, l.teacher_id) then raise exception 'forbidden'; end if;
  if l.status <> 'scheduled' then raise exception 'not_active'; end if;
  if now() < l.start_at - interval '15 minutes' then raise exception 'too_early'; end if;
  if now() > l.start_at + make_interval(mins => l.duration_min) then raise exception 'ended'; end if;
  if auth.uid() = l.student_id then
    update public.lessons set student_joined_at = coalesce(student_joined_at, now()) where id = l.id;
  else
    update public.lessons set teacher_joined_at = coalesce(teacher_joined_at, now()) where id = l.id;
  end if;
  return l.room;
end $$;
grant execute on function public.join_lesson(uuid) to authenticated;

-- تبديل ساعة في جدول توفر المعلم (بتوقيته)
create or replace function public.toggle_availability(p_dow int, p_hour int)
returns boolean language plpgsql security definer set search_path = public as $$
begin
  if public.my_role() <> 'teacher' then raise exception 'not_teacher'; end if;
  if exists (select 1 from public.availability where teacher_id = auth.uid() and dow = p_dow and hour = p_hour) then
    delete from public.availability where teacher_id = auth.uid() and dow = p_dow and hour = p_hour;
    return false;
  end if;
  insert into public.availability(teacher_id, dow, hour) values (auth.uid(), p_dow, p_hour);
  return true;
end $$;
grant execute on function public.toggle_availability(int,int) to authenticated;

-- شراء باقة. ⚠️ نسخة تجريبية: في الإنتاج تُستبدل بـ Webhook من بوابة الدفع (مُيسّر / Tap / Stripe)
-- يمكن إيقافها بتعيين app_settings.demo_payments = false
create table if not exists public.app_settings (key text primary key, value jsonb not null);
alter table public.app_settings enable row level security;
drop policy if exists settings_admin on public.app_settings;
create policy settings_admin on public.app_settings for all to authenticated using (public.is_admin()) with check (public.is_admin());
insert into public.app_settings(key, value) values ('demo_payments', 'true') on conflict do nothing;

create or replace function public.grant_package(p_student uuid, p_package text, p_provider text, p_ref text)
returns void language plpgsql security definer set search_path = public as $$
declare pk public.packages;
begin
  select * into pk from public.packages where id = p_package and active;
  if pk.id is null then raise exception 'package_not_found'; end if;
  perform set_config('tashkeel.trusted','on',true);
  insert into public.payments(student_id, package_id, amount_usd, status, provider, provider_ref)
  values (p_student, pk.id, pk.price_usd, 'paid', p_provider, p_ref);
  update public.profiles set package_id = pk.id, credits = credits + pk.lessons, stage = 'active' where id = p_student;
  perform public.notify(p_student, 'pay', 'تم تفعيل الباقة ' || pk.name || ': أُضيف ' || pk.lessons || ' درساً إلى رصيدك', '{in_app,email}');
end $$;
revoke execute on function public.grant_package(uuid,text,text,text) from public, anon, authenticated;

create or replace function public.demo_purchase(p_package text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if coalesce((select value::text from public.app_settings where key = 'demo_payments'), 'false') <> 'true' then
    raise exception 'demo_payments_disabled';
  end if;
  if public.my_role() <> 'student' then raise exception 'not_student'; end if;
  perform public.grant_package(auth.uid(), p_package, 'demo', null);
end $$;
grant execute on function public.demo_purchase(text) to authenticated;

-- درس تجريبي مجاني (مرة واحدة)
create or replace function public.start_trial()
returns void language plpgsql security definer set search_path = public as $$
declare me public.profiles;
begin
  select * into me from public.profiles where id = auth.uid() for update;
  if me.role <> 'student' then raise exception 'not_student'; end if;
  if me.trial_used or exists (select 1 from public.lessons where student_id = me.id) then raise exception 'trial_used'; end if;
  perform set_config('tashkeel.trusted','on',true);
  update public.profiles set credits = credits + 1, stage = 'trial', trial_used = true where id = me.id;
  perform public.notify(me.id, 'pay', 'أُضيف درس تجريبي مجاني إلى رصيدك. اختر معلمك وموعدك.', '{in_app,email}');
end $$;
grant execute on function public.start_trial() to authenticated;

-- أدوات الإدارة
create or replace function public.admin_set_stage(p_student uuid, p_stage public.crm_stage)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.is_admin() then raise exception 'forbidden'; end if;
  update public.profiles set stage = p_stage where id = p_student and role = 'student';
  insert into public.crm_notes(student_id, author_id, body)
  values (p_student, auth.uid(), 'نُقل إلى مرحلة: ' || case p_stage when 'lead' then 'عميل محتمل' when 'trial' then 'درس تجريبي'
          when 'active' then 'مشترك نشط' when 'renewal' then 'تجديد قريب' else 'منقطع' end);
end $$;
grant execute on function public.admin_set_stage(uuid,public.crm_stage) to authenticated;

create or replace function public.admin_add_credit(p_student uuid, p_amount int default 1)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.is_admin() then raise exception 'forbidden'; end if;
  update public.profiles set credits = credits + greatest(p_amount,1) where id = p_student and role = 'student';
  insert into public.crm_notes(student_id, author_id, body) values (p_student, auth.uid(), 'أُضيف ' || greatest(p_amount,1) || ' درس تعويضي إلى الرصيد');
  perform public.notify(p_student, 'pay', 'أضافت الإدارة درساً تعويضياً إلى رصيدك.', '{in_app,email}');
end $$;
grant execute on function public.admin_add_credit(uuid,int) to authenticated;

create or replace function public.mark_notifications_read()
returns void language sql security definer set search_path = public as $$
  update public.notifications set read_at = now() where user_id = auth.uid() and read_at is null
$$;
grant execute on function public.mark_notifications_read() to authenticated;

-- =========================================================
-- التذكيرات وإغلاق الدروس (تُشغَّل كل دقيقة عبر pg_cron)
-- =========================================================
create or replace function public.process_reminders()
returns int language plpgsql security definer set search_path = public as $$
declare r record; n int := 0;
begin
  perform set_config('tashkeel.trusted','on',true);

  -- تذكير صباح يوم الدرس (من الساعة 7 صباحاً بتوقيت الطالب، إذا بقي على الدرس أكثر من ساعة)
  for r in
    select l.*, s.full_name sname, s.timezone stz, t.full_name tname, t.timezone ttz
    from public.lessons l
    join public.profiles s on s.id = l.student_id
    join public.profiles t on t.id = l.teacher_id
    where l.status = 'scheduled' and not l.reminded_day
      and l.start_at - now() > interval '60 minutes'
      and (l.start_at at time zone s.timezone)::date = (now() at time zone s.timezone)::date
      and extract(hour from now() at time zone s.timezone) >= 7
  loop
    update public.lessons set reminded_day = true where id = r.id;
    perform public.notify(r.student_id, 'day', 'لديك درس اليوم مع ' || r.tname || ' الساعة ' || to_char(r.start_at at time zone r.stz, 'HH24:MI'), '{in_app,email}', r.id);
    perform public.notify(r.teacher_id, 'day', 'لديك درس اليوم مع ' || r.sname || ' الساعة ' || to_char(r.start_at at time zone r.ttz, 'HH24:MI'), '{in_app,email}', r.id);
    n := n + 2;
  end loop;

  -- تذكير قبل الموعد بساعة مع رابط الغرفة
  for r in
    select l.*, s.full_name sname, t.full_name tname
    from public.lessons l
    join public.profiles s on s.id = l.student_id
    join public.profiles t on t.id = l.teacher_id
    where l.status = 'scheduled' and not l.reminded_hour
      and l.start_at > now() and l.start_at - now() <= interval '60 minutes'
  loop
    update public.lessons set reminded_hour = true, reminded_day = true where id = r.id;
    perform public.notify(r.student_id, 'remind', 'تذكير: درسك مع ' || r.tname || ' يبدأ خلال ' ||
            greatest(1, ceil(extract(epoch from r.start_at - now())/60))::int || ' دقيقة. رابط الغرفة: ' || r.room, '{in_app,email,whatsapp}', r.id);
    perform public.notify(r.teacher_id, 'remind', 'تذكير: درسك مع ' || r.sname || ' يبدأ خلال ' ||
            greatest(1, ceil(extract(epoch from r.start_at - now())/60))::int || ' دقيقة. رابط الغرفة: ' || r.room, '{in_app,email,whatsapp}', r.id);
    n := n + 2;
  end loop;

  -- إغلاق الدروس المنتهية: مكتمل إذا حضر الطالب، وإلا "لم يحضر"
  update public.lessons
     set status = case when student_joined_at is not null then 'done'::public.lesson_status else 'noshow'::public.lesson_status end
   where status = 'scheduled' and start_at + make_interval(mins => duration_min) < now();

  -- مرحلة "تجديد قريب" لمن بقي له درس واحد أو أقل
  update public.profiles set stage = 'renewal'
   where role = 'student' and stage = 'active' and credits <= 1;
  return n;
end $$;
revoke execute on function public.process_reminders() from public, anon, authenticated;
