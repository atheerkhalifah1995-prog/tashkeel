# تشكيل · منصة تعليم العربية لغير الناطقين بها

منصة متكاملة: موقع تعريفي، بوابة الطالب، منصة المعلم، لوحة تحكم CRM، وغرفة درس بالفيديو ومشاركة الشاشة. الواجهة ملف HTML واحد، وقاعدة البيانات والمصادقة والتنبيهات على **Supabase**.

```
web/
  index.html            ← المنصة كاملة (الواجهة + البوابات + غرفة الدرس)
  config.example.js     ← انسخه باسم config.js وضع مفاتيح Supabase
supabase/
  migrations/           ← الجداول، الصلاحيات (RLS)، دوال الحجز والتذكير، Realtime وcron
  seed.sql              ← الباقات وحسابات تجريبية
  functions/dispatch-notifications/  ← إرسال البريد (Resend) وواتساب (Cloud API)
  functions/admin-teachers/          ← إضافة معلم من لوحة التحكم (ينشئ حساب الدخول)
.github/workflows/
  pages.yml             ← نشر الواجهة على GitHub Pages
  supabase.yml          ← تطبيق الترحيلات ونشر الدالة تلقائياً
```

## وضعا التشغيل
- **بدون `config.js`**: وضع تجريبي، والبيانات محفوظة في المتصفح فقط. مناسب للعرض.
- **مع `config.js`**: وضع الإنتاج على Supabase: حسابات حقيقية، وحجز يتحقق منه الخادم، وتنبيهات حية، والاتصال المرئي بين جهازين مختلفين عبر Supabase Realtime.

## قاعدة البيانات
| الجدول | المحتوى |
|---|---|
| `profiles` | كل المستخدمين: الدور (طالب/معلم/مدير)، الدولة، اللغة الأم، المستوى، المنطقة الزمنية، الباقة، الرصيد، مرحلة CRM |
| `teachers` | التخصص، اللغات، النبذة، التقييم، الصورة، أجر الدرس، الحالة |
| `availability` | ساعات توفر المعلم الأسبوعية بتوقيته |
| `lessons` | الدروس، الغرفة، حالة التذكيرات، وقت دخول كل طرف |
| `lesson_messages` | محادثة غرفة الدرس |
| `packages` / `payments` | الباقات والمدفوعات |
| `notifications` | التنبيهات وقنواتها (منصة/بريد/واتساب) وحالة الإرسال |
| `crm_notes` | ملاحظات متابعة الإدارة |

**دوال الخادم (RPC):** `book_lesson` (يتحقق من الرصيد والتوفر ويمنع التعارض)، `cancel_lesson` (يعيد الرصيد إذا كان الإلغاء قبل 12 ساعة)، `join_lesson` (تُفتح الغرفة قبل الموعد بـ15 دقيقة فقط)، `available_slots`، `toggle_availability`، `start_trial`، `demo_purchase`، `admin_set_stage`، `admin_add_credit`، `process_reminders`.

**إضافة المعلمين:** من لوحة التحكم ← المعلمون ← «إضافة معلم». يُنشأ حساب الدخول عبر دالة `admin-teachers` (للمدير فقط)، وتُرفع الصورة إلى Storage في `teacher-photos`.

**تطبيق على الهاتف (PWA):** يمكن تثبيت المنصة من المتصفح كتطبيق بأيقونته (`manifest.webmanifest` و`sw.js` و`icons/`). في Android/Chrome يظهر زر «تثبيت التطبيق»، وفي iPhone: Safari ← المشاركة ← «إضافة إلى الشاشة الرئيسية».

**إشعارات الهاتف (Web Push):** يفعّلها المستخدم من التطبيق، فتُحفظ في `push_subscriptions`. عند إنشاء أي تنبيه يستدعي Trigger دالة `dispatch-notifications` فوراً، فترسل الإشعار لكل أجهزة المستخدم، ويتولى `pg_cron` كل دقيقة ما فات. مفاتيح VAPID: العام في `web/config.js`، والخاص في Vault (`vapid_private`). في iPhone تعمل الإشعارات بعد إضافة التطبيق للشاشة الرئيسية (iOS 16.4+).

**الحماية:** RLS على كل الجداول. الطالب لا يرى إلا بياناته، والمعلم يرى طلابه ودروسه فقط، والمدير يرى كل شيء. الرصيد والدور والمرحلة لا تتغير إلا عبر دوال الخادم.

**التذكيرات:** يشغّل `pg_cron` كل دقيقة دالة `process_reminders`، فتُنشئ تذكير صباح يوم الدرس وتذكيراً قبل الموعد بساعة، وتغلق الدروس المنتهية (مكتمل أو لم يحضر). بعدها ترسل دالة `dispatch-notifications` البريد وواتساب.

## الحالة الحالية
- مشروع Supabase: `tashkeel` (المرجع `wirgjwkfyqggjfqulfhv`، منطقة فرانكفورت). طُبّقت عليه كل الترحيلات والبيانات الأولية، والتذكيرات تعمل كل دقيقة.
- `web/config.js` مضبوط على هذا المشروع. المفتاح العام آمن للنشر.
- كلمة مرور حساب الإدارة على المشروع المنشور ليست `Tashkeel@2026`؛ سُلّمت لصاحب المشروع خارج المستودع.

## خطوات الإطلاق (لمشروع جديد)
1. **أنشئ مشروعاً على Supabase**، ثم طبّق الترحيلات بالترتيب ثم `seed.sql`، إما من SQL Editor أو بالأمر:
   ```bash
   supabase link --project-ref <REF>
   supabase db push
   psql "$DATABASE_URL" -f supabase/seed.sql
   ```
2. **التذكيرات:** فعّل إضافتي `pg_cron` و`pg_net` من Database → Extensions، ثم احفظ سرّين في Vault:
   ```sql
   select vault.create_secret('https://<REF>.supabase.co', 'project_url');
   select vault.create_secret('<SERVICE_ROLE_KEY>', 'service_role_key');
   ```
3. **الإرسال:** انشر الدالة بالأمر `supabase functions deploy dispatch-notifications`، وأضف أسرارها:
   `RESEND_API_KEY`، `MAIL_FROM`، `APP_URL`، و`WHATSAPP_TOKEN` و`WHATSAPP_PHONE_ID` إن أردت واتساب.
4. **المصادقة:** في Authentication → URL Configuration أضف رابط GitHub Pages في Site URL وRedirect URLs. وفي Authentication → Providers → Email قرر إن كنت تريد تأكيد البريد قبل الدخول.
5. **GitHub Pages:** فعّل Pages من Settings → Pages واختر المصدر GitHub Actions. أضف في Settings → Variables المتغيرين `SUPABASE_URL` و`SUPABASE_ANON_KEY`.
6. **(اختياري) النشر التلقائي لقاعدة البيانات:** أضف المتغير `SUPABASE_PROJECT_REF`، والسرّين `SUPABASE_ACCESS_TOKEN` و`SUPABASE_DB_PASSWORD`.

## الحسابات التجريبية (من seed.sql)
كلمة المرور لكل الحسابات: `Tashkeel@2026`. **غيّرها أو احذف الحسابات قبل الإطلاق.**
- الإدارة: `admin@tashkeel.app`
- المعلمون: `noura@`، `khaled@`، `reem@`، `omar@`، `haya@`، `faisal@tashkeel.app`
- الطلاب: `emily@demo.com`، `lucas@demo.com`، `aiko@demo.com`

## قبل الإطلاق التجاري
- **الدفع:** اربط بوابة دفع (مُيسّر أو Tap أو Stripe) بـ Webhook يستدعي `grant_package`، ثم أوقف الدفع التجريبي:
  `update app_settings set value='false' where key='demo_payments';`
- **TURN:** أضف خادم TURN (coturn أو خدمة مُدارة) في `iceServers` حتى يعمل الاتصال خلف الشبكات المقيدة. للتسجيل وللدروس الجماعية يُفضَّل LiveKit أو Daily.
- **صور المعلمين:** الصور الحالية مولّدة. استبدلها بصور المعلمين الحقيقيين عبر `teachers.photo_url`.
- **واتساب:** اعتمد قالب رسالة من Meta باسم `lesson_reminder` فيه متغير واحد.
