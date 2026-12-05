-- =========================================================
-- تشكيل · بيانات أولية (الباقات + حسابات تجريبية)
-- كلمة مرور الحسابات التجريبية: Tashkeel@2026  ← غيّرها أو احذف الحسابات قبل الإطلاق
-- =========================================================

insert into public.packages (id, name, lessons, price_usd, description, features, is_best, sort) values
 ('basic',   'الأساسية', 8,  79,  'درسان أسبوعياً',     '{"8 دروس فردية شهرياً","اختيار حر للمعلم","تذكيرات قبل كل درس"}', false, 1),
 ('pro',     'المتقدمة', 12, 119, 'ثلاثة دروس أسبوعياً', '{"12 درساً فردياً شهرياً","متابعة المستوى شهرياً","أولوية في المواعيد","مواد مراجعة بعد الدرس"}', true, 2),
 ('intense', 'المكثفة',  20, 179, 'خمسة دروس أسبوعياً',  '{"20 درساً فردياً شهرياً","خطة تعلم مخصصة","تقييم شهري مع المعلم","دعم مباشر"}', false, 3)
on conflict (id) do update set name = excluded.name, lessons = excluded.lessons, price_usd = excluded.price_usd,
  description = excluded.description, features = excluded.features, is_best = excluded.is_best, sort = excluded.sort;

-- إنشاء مستخدم في auth مع هوية بريدية (للحسابات التجريبية فقط)
create or replace function pg_temp.mk_user(p_id uuid, p_email text, p_name text, p_meta jsonb default '{}')
returns void language plpgsql as $$
begin
  insert into auth.users (instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
                          raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
                          confirmation_token, recovery_token, email_change, email_change_token_new)
  values ('00000000-0000-0000-0000-000000000000', p_id, 'authenticated', 'authenticated', p_email,
          extensions.crypt('Tashkeel@2026', extensions.gen_salt('bf')), now(),
          '{"provider":"email","providers":["email"]}', jsonb_build_object('full_name', p_name) || p_meta,
          now(), now(), '', '', '', '')
  on conflict (id) do nothing;
  insert into auth.identities (id, user_id, provider_id, identity_data, provider, last_sign_in_at, created_at, updated_at)
  values (gen_random_uuid(), p_id, p_id::text, jsonb_build_object('sub', p_id::text, 'email', p_email, 'email_verified', true),
          'email', now(), now(), now())
  on conflict do nothing;
end $$;

select pg_temp.mk_user('00000000-0000-4000-a000-000000000001', 'admin@tashkeel.app', 'مدير المنصة', '{"timezone":"Asia/Riyadh"}');
select pg_temp.mk_user('00000000-0000-4000-b000-000000000001', 'noura@tashkeel.app',  'أ. نورة الحربي',   '{"timezone":"Asia/Riyadh"}');
select pg_temp.mk_user('00000000-0000-4000-b000-000000000002', 'khaled@tashkeel.app', 'أ. خالد العتيبي',  '{"timezone":"Asia/Riyadh"}');
select pg_temp.mk_user('00000000-0000-4000-b000-000000000003', 'reem@tashkeel.app',   'أ. ريم الشمري',    '{"timezone":"Asia/Riyadh"}');
select pg_temp.mk_user('00000000-0000-4000-b000-000000000004', 'omar@tashkeel.app',   'أ. عمر الزهراني',  '{"timezone":"Asia/Riyadh"}');
select pg_temp.mk_user('00000000-0000-4000-b000-000000000005', 'haya@tashkeel.app',   'أ. هيا القحطاني',  '{"timezone":"Asia/Riyadh"}');
select pg_temp.mk_user('00000000-0000-4000-b000-000000000006', 'faisal@tashkeel.app', 'أ. فيصل الدوسري',  '{"timezone":"Asia/Riyadh"}');
select pg_temp.mk_user('00000000-0000-4000-c000-000000000001', 'emily@demo.com', 'Emily Carter',
  '{"country":"المملكة المتحدة","native_language":"English","level":"متوسط","timezone":"Europe/London"}');
select pg_temp.mk_user('00000000-0000-4000-c000-000000000002', 'lucas@demo.com', 'Lucas Martin',
  '{"country":"فرنسا","native_language":"Français","level":"مبتدئ","timezone":"Europe/Paris"}');
select pg_temp.mk_user('00000000-0000-4000-c000-000000000003', 'aiko@demo.com', 'Aiko Tanaka',
  '{"country":"اليابان","native_language":"日本語","level":"أساسي","timezone":"Asia/Tokyo"}');

update public.profiles set role = 'admin' where id = '00000000-0000-4000-a000-000000000001';
update public.profiles set role = 'teacher' where email like '%@tashkeel.app' and role <> 'admin';
update public.profiles set package_id = 'pro', credits = 9, stage = 'active', trial_used = true where email = 'emily@demo.com';
update public.profiles set package_id = 'basic', credits = 1, stage = 'renewal', trial_used = true where email = 'lucas@demo.com';
update public.profiles set stage = 'lead' where email = 'aiko@demo.com';

insert into public.teachers (id, specialty, languages, bio, rating, color, photo_key) values
 ('00000000-0000-4000-b000-000000000001', 'المحادثة والنطق',  'English · Français', 'تركّز على الطلاقة اليومية وتصحيح النطق.', 4.9, '#b08a3e', 't1'),
 ('00000000-0000-4000-b000-000000000002', 'القواعد والكتابة', 'English',            'يبني أساساً نحوياً متيناً بخطوات واضحة.', 4.8, '#2f5aa8', 't2'),
 ('00000000-0000-4000-b000-000000000003', 'العربية للأطفال',  'English · Español',  'دروس تفاعلية مناسبة للأعمار من 6 إلى 12.', 4.9, '#7a4a8c', 't3'),
 ('00000000-0000-4000-b000-000000000004', 'العربية للأعمال',  'English · Deutsch',  'مصطلحات الاجتماعات والمراسلات والعروض.', 4.7, '#2f7a60', 't4'),
 ('00000000-0000-4000-b000-000000000005', 'القرآن والتجويد',  'English · Türkçe',   'قراءة صحيحة وأحكام التجويد من الصفر.', 5.0, '#a14c3f', 't5'),
 ('00000000-0000-4000-b000-000000000006', 'اللهجة السعودية',  'English · 中文',     'لهجة الحياة اليومية والعمل في المملكة.', 4.8, '#356c8c', 't6')
on conflict (id) do nothing;

-- ساعات توفر افتراضية: من الأحد إلى الخميس + السبت
insert into public.availability (teacher_id, dow, hour)
select t.id, d, h
from public.teachers t, generate_series(0,6) d, unnest(array[9,10,11,13,14,16,17,18,19,20,21]) with ordinality as x(h, i)
where d <> 5 and (i + d + right(t.photo_key,1)::int) % 3 <> 0
on conflict do nothing;

-- درس قريب لـ Emily لتجربة التذكير والغرفة، ومدفوعات تجريبية
insert into public.lessons (student_id, teacher_id, start_at)
values ('00000000-0000-4000-c000-000000000001', '00000000-0000-4000-b000-000000000001',
        date_trunc('hour', now()) + interval '2 hours')
on conflict do nothing;

insert into public.payments (student_id, package_id, amount_usd, provider, created_at) values
 ('00000000-0000-4000-c000-000000000001', 'pro',   119, 'demo', now() - interval '20 days'),
 ('00000000-0000-4000-c000-000000000002', 'basic', 79,  'demo', now() - interval '27 days');
