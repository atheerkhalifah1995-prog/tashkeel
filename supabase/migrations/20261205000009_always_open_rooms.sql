-- غرف تجريبية مفتوحة دائماً (always_open): تُدخل في أي وقت، ولا تُرسل لها تذكيرات، ولا تُغلق تلقائياً
alter table public.lessons add column if not exists always_open boolean not null default false;

create or replace function public.join_lesson(p_lesson uuid)
returns text language plpgsql security definer set search_path = public as $$
declare l public.lessons;
begin
  select * into l from public.lessons where id = p_lesson;
  if l.id is null then raise exception 'not_found'; end if;
  if auth.uid() not in (l.student_id, l.teacher_id) then raise exception 'forbidden'; end if;
  if l.status = 'cancelled' then raise exception 'not_active'; end if;
  if not l.always_open then
    if l.status <> 'scheduled' then raise exception 'not_active'; end if;
    if now() < l.start_at - interval '15 minutes' then raise exception 'too_early'; end if;
    if now() > l.start_at + make_interval(mins => l.duration_min) then raise exception 'ended'; end if;
  end if;
  if auth.uid() = l.student_id then
    update public.lessons set student_joined_at = coalesce(student_joined_at, now()) where id = l.id;
  else
    update public.lessons set teacher_joined_at = coalesce(teacher_joined_at, now()) where id = l.id;
  end if;
  return l.room;
end $$;
grant execute on function public.join_lesson(uuid) to authenticated;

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
    where l.status = 'scheduled' and not l.always_open and not l.reminded_day
      and l.start_at - now() > interval '60 minutes'
      and (l.start_at at time zone s.timezone)::date = (now() at time zone s.timezone)::date
      and extract(hour from now() at time zone s.timezone) >= 7
  loop
    update public.lessons set reminded_day = true where id = r.id;
    perform public.notify(r.student_id, 'day', 'لديك درس اليوم مع ' || r.tname || ' الساعة ' || to_char(r.start_at at time zone r.stz, 'HH24:MI'), '{in_app,email}', r.id);
    perform public.notify(r.teacher_id, 'day', 'لديك درس اليوم مع ' || r.sname || ' الساعة ' || to_char(r.start_at at time zone r.ttz, 'HH24:MI'), '{in_app,email}', r.id);
    n := n + 2;
  end loop;

  -- تذكير قبل الموعد بساعة مع رقم الغرفة
  for r in
    select l.*, s.full_name sname, t.full_name tname
    from public.lessons l
    join public.profiles s on s.id = l.student_id
    join public.profiles t on t.id = l.teacher_id
    where l.status = 'scheduled' and not l.always_open and not l.reminded_hour
      and l.start_at > now() and l.start_at - now() <= interval '60 minutes'
  loop
    update public.lessons set reminded_hour = true, reminded_day = true where id = r.id;
    perform public.notify(r.student_id, 'remind', 'تذكير: درسك مع ' || r.tname || ' يبدأ خلال ' ||
            greatest(1, ceil(extract(epoch from r.start_at - now())/60))::int || ' دقيقة. رقم الغرفة: ' || r.room, '{in_app,email,whatsapp}', r.id);
    perform public.notify(r.teacher_id, 'remind', 'تذكير: درسك مع ' || r.sname || ' يبدأ خلال ' ||
            greatest(1, ceil(extract(epoch from r.start_at - now())/60))::int || ' دقيقة. رقم الغرفة: ' || r.room, '{in_app,email,whatsapp}', r.id);
    n := n + 2;
  end loop;

  -- إغلاق الدروس المنتهية: مكتمل إذا حضر الطالب، وإلا "لم يحضر"
  update public.lessons
     set status = case when student_joined_at is not null then 'done'::public.lesson_status else 'noshow'::public.lesson_status end
   where status = 'scheduled' and not always_open and start_at + make_interval(mins => duration_min) < now();

  -- مرحلة "تجديد قريب" لمن بقي له درس واحد أو أقل
  update public.profiles set stage = 'renewal'
   where role = 'student' and stage = 'active' and credits <= 1;
  return n;
end $$;
revoke execute on function public.process_reminders() from public, anon, authenticated;

-- مثال لإنشاء غرفة تجريبية بين معلم وطالب:
--   insert into public.lessons (student_id, teacher_id, start_at, duration_min, always_open, reminded_day, reminded_hour)
--   values ('<STUDENT_ID>', '<TEACHER_ID>', date_trunc('minute', now()), 180, true, true, true);
