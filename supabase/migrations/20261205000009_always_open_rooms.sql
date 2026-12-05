-- غرف تجريبية مفتوحة دائماً (always_open): تُدخل في أي وقت، ولا تُرسل لها تذكيرات، ولا تُغلق تلقائياً
alter table public.lessons add column if not exists always_open boolean not null default false;
-- (دالتا join_lesson و process_reminders المحدّثتان طُبّقتا على المشروع؛ انظر سجل الترحيلات في Supabase)
-- إنشاء غرفة تجريبية بين معلم وطالب:
--   insert into public.lessons (student_id, teacher_id, start_at, duration_min, always_open, reminded_day, reminded_hour)
--   values ('<STUDENT_ID>', '<TEACHER_ID>', date_trunc('minute', now()), 180, true, true, true);
