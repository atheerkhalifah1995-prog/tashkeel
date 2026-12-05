-- =========================================================
-- تشكيل · المخطط الأساسي لقاعدة البيانات
-- =========================================================
create extension if not exists pgcrypto;

do $$ begin
  create type public.user_role as enum ('student','teacher','admin');
exception when duplicate_object then null; end $$;
do $$ begin
  create type public.crm_stage as enum ('lead','trial','active','renewal','churned');
exception when duplicate_object then null; end $$;
do $$ begin
  create type public.lesson_status as enum ('scheduled','done','cancelled','noshow');
exception when duplicate_object then null; end $$;

-- الباقات
create table if not exists public.packages (
  id          text primary key,
  name        text not null,
  lessons     int  not null check (lessons > 0),
  price_usd   numeric(10,2) not null check (price_usd >= 0),
  description text,
  features    text[] not null default '{}',
  is_best     boolean not null default false,
  active      boolean not null default true,
  sort        int not null default 0
);

-- الملفات الشخصية (طالب / معلم / مدير)
create table if not exists public.profiles (
  id              uuid primary key references auth.users(id) on delete cascade,
  role            public.user_role not null default 'student',
  full_name       text not null default '',
  email           text not null,
  phone           text,
  country         text,
  native_language text,
  level           text not null default 'مبتدئ',
  timezone        text not null default 'UTC',
  package_id      text references public.packages(id),
  credits         int  not null default 0 check (credits >= 0),
  stage           public.crm_stage not null default 'lead',
  trial_used      boolean not null default false,
  created_at      timestamptz not null default now()
);
create index if not exists profiles_role_idx  on public.profiles(role);
create index if not exists profiles_stage_idx on public.profiles(stage);

-- بيانات المعلمين
create table if not exists public.teachers (
  id         uuid primary key references public.profiles(id) on delete cascade,
  specialty  text not null,
  languages  text,
  bio        text,
  rating     numeric(2,1) not null default 5.0 check (rating between 0 and 5),
  color      text not null default '#1c3163',
  photo_key  text,
  photo_url  text,
  rate_usd   numeric(10,2) not null default 12,
  active     boolean not null default true,
  created_at timestamptz not null default now()
);

-- ساعات التوفر الأسبوعية (بتوقيت المعلم المحفوظ في profiles.timezone)
create table if not exists public.availability (
  teacher_id uuid not null references public.teachers(id) on delete cascade,
  dow        smallint not null check (dow between 0 and 6),   -- 0 = الأحد
  hour       smallint not null check (hour between 0 and 23),
  primary key (teacher_id, dow, hour)
);

-- معرّف غرفة غير قابل للتخمين مثل: k7m-p2x-9qa
create or replace function public.gen_room() returns text
language sql volatile set search_path = public as $$
  select string_agg(substr('abcdefghjkmnpqrstuvwxyz23456789', 1 + floor(random()*31)::int, 1), '')
  from generate_series(1,9)
$$;

create or replace function public.format_room(r text) returns text
language sql immutable set search_path = public as $$ select substr(r,1,3)||'-'||substr(r,4,3)||'-'||substr(r,7,3) $$;

-- الدروس
create table if not exists public.lessons (
  id                 uuid primary key default gen_random_uuid(),
  student_id         uuid not null references public.profiles(id) on delete cascade,
  teacher_id         uuid not null references public.teachers(id) on delete cascade,
  start_at           timestamptz not null,
  duration_min       int not null default 50 check (duration_min between 15 and 180),
  status             public.lesson_status not null default 'scheduled',
  room               text not null unique default public.format_room(public.gen_room()),
  reminded_day       boolean not null default false,
  reminded_hour      boolean not null default false,
  student_joined_at  timestamptz,
  teacher_joined_at  timestamptz,
  cancelled_by       uuid references public.profiles(id),
  cancelled_at       timestamptz,
  created_at         timestamptz not null default now()
);
-- منع حجز نفس الساعة مرتين للمعلم أو للطالب
create unique index if not exists lessons_teacher_slot on public.lessons(teacher_id, start_at) where status <> 'cancelled';
create unique index if not exists lessons_student_slot on public.lessons(student_id, start_at) where status <> 'cancelled';
create index if not exists lessons_start_idx on public.lessons(start_at);
create index if not exists lessons_status_start_idx on public.lessons(status, start_at);
create index if not exists lessons_student_idx on public.lessons(student_id);
create index if not exists lessons_teacher_idx on public.lessons(teacher_id);

-- محادثة غرفة الدرس
create table if not exists public.lesson_messages (
  id         bigint generated always as identity primary key,
  lesson_id  uuid not null references public.lessons(id) on delete cascade,
  sender_id  uuid not null references public.profiles(id) on delete cascade,
  body       text not null check (length(body) between 1 and 2000),
  created_at timestamptz not null default now()
);
create index if not exists lesson_messages_lesson_idx on public.lesson_messages(lesson_id, created_at);

-- المدفوعات
create table if not exists public.payments (
  id           uuid primary key default gen_random_uuid(),
  student_id   uuid not null references public.profiles(id) on delete cascade,
  package_id   text not null references public.packages(id),
  amount_usd   numeric(10,2) not null,
  status       text not null default 'paid' check (status in ('pending','paid','refunded','failed')),
  provider     text not null default 'demo',     -- moyasar | tap | stripe | demo
  provider_ref text,
  created_at   timestamptz not null default now()
);
create index if not exists payments_created_idx on public.payments(created_at desc);
create index if not exists payments_student_idx on public.payments(student_id);

-- التنبيهات (داخل المنصة + بريد + واتساب)
create table if not exists public.notifications (
  id                uuid primary key default gen_random_uuid(),
  user_id           uuid not null references public.profiles(id) on delete cascade,
  type              text not null default 'info',  -- confirm | day | remind | cancel | pay | info
  body              text not null,
  channels          text[] not null default '{in_app}',
  lesson_id         uuid references public.lessons(id) on delete set null,
  read_at           timestamptz,
  email_sent_at     timestamptz,
  whatsapp_sent_at  timestamptz,
  created_at        timestamptz not null default now()
);
create index if not exists notifications_user_idx on public.notifications(user_id, created_at desc);
create index if not exists notifications_pending_email_idx on public.notifications(created_at) where email_sent_at is null and 'email' = any(channels);

-- ملاحظات المتابعة في CRM
create table if not exists public.crm_notes (
  id         bigint generated always as identity primary key,
  student_id uuid not null references public.profiles(id) on delete cascade,
  author_id  uuid references public.profiles(id) on delete set null,
  body       text not null check (length(body) between 1 and 2000),
  created_at timestamptz not null default now()
);
create index if not exists crm_notes_student_idx on public.crm_notes(student_id, created_at desc);
