// تشكيل · إضافة معلم جديد من لوحة التحكم (للمدير فقط)
// ينشئ حساب دخول للمعلم، ويضبط دوره، ويضيف بياناته وساعات توفر افتراضية.
import { createClient } from "https://esm.sh/@supabase/supabase-js@2.45.4";

const URL = Deno.env.get("SUPABASE_URL")!;
const SERVICE = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const ANON = Deno.env.get("SUPABASE_ANON_KEY")!;
const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ error: "method_not_allowed" }, 405);

  // التحقق من أن المستدعي مدير
  const caller = createClient(URL, ANON, { global: { headers: { Authorization: req.headers.get("Authorization") ?? "" } }, auth: { persistSession: false } });
  const { data: { user } } = await caller.auth.getUser();
  if (!user) return json({ error: "unauthorized" }, 401);
  const admin = createClient(URL, SERVICE, { auth: { persistSession: false } });
  const { data: me } = await admin.from("profiles").select("role").eq("id", user.id).single();
  if (me?.role !== "admin") return json({ error: "forbidden" }, 403);

  let b: Record<string, unknown>;
  try { b = await req.json(); } catch { return json({ error: "bad_json" }, 400); }
  const s = (k: string, max = 300) => String(b[k] ?? "").trim().slice(0, max);
  const full_name = s("full_name", 120), email = s("email", 200).toLowerCase(), password = s("password", 128);
  const specialty = s("specialty", 120);
  if (!full_name || !/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(email) || password.length < 8 || !specialty) {
    return json({ error: "invalid_input" }, 400);
  }

  const { data: created, error: e1 } = await admin.auth.admin.createUser({
    email, password, email_confirm: true,
    user_metadata: { full_name, timezone: s("timezone", 60) || "Asia/Riyadh" },
  });
  if (e1 || !created.user) return json({ error: /already|exists|registered/i.test(e1?.message ?? "") ? "email_exists" : (e1?.message ?? "create_failed") }, 400);
  const id = created.user.id;

  const { error: e2 } = await admin.from("profiles").update({ role: "teacher", full_name, phone: s("phone", 40) || null }).eq("id", id);
  const { error: e3 } = await admin.from("teachers").insert({
    id, specialty,
    languages: s("languages", 200) || null,
    bio: s("bio", 600) || null,
    color: /^#[0-9a-f]{6}$/i.test(s("color", 7)) ? s("color", 7) : "#1c3163",
    rate_usd: Number(b.rate_usd) > 0 ? Number(b.rate_usd) : 12,
    rating: 5.0,
  });
  if (e2 || e3) {
    await admin.auth.admin.deleteUser(id);
    return json({ error: (e2 ?? e3)!.message }, 400);
  }

  // ساعات افتراضية: الأحد–الخميس، 4 إلى 9 مساءً بتوقيت المعلم (يعدّلها المعلم من جدوله)
  if (b.default_hours !== false) {
    const rows = [0, 1, 2, 3, 4].flatMap((dow) => [16, 17, 18, 19, 20, 21].map((hour) => ({ teacher_id: id, dow, hour })));
    await admin.from("availability").insert(rows);
  }
  return json({ id, email });
});
