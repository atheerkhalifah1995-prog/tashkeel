// تشكيل · إرسال التنبيهات بالبريد (Resend) وواتساب (WhatsApp Cloud API)
// تُستدعى كل دقيقة من pg_cron (تُنشر مع verify_jwt=false وتتحقق بسرّ Vault). المتغيرات (Edge Function secrets):
//   RESEND_API_KEY, MAIL_FROM            ← للبريد
//   WHATSAPP_TOKEN, WHATSAPP_PHONE_ID    ← لواتساب (اختياري)
//   WHATSAPP_TEMPLATE (افتراضي: lesson_reminder), WHATSAPP_LANG (افتراضي: ar)
//   APP_URL ← رابط المنصة المنشورة، يُضاف إلى الرسائل
// SUPABASE_URL و SUPABASE_SERVICE_ROLE_KEY متاحان تلقائياً داخل Supabase.
import { createClient } from "https://esm.sh/@supabase/supabase-js@2.45.4";

const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
  auth: { persistSession: false },
});
const APP_URL = Deno.env.get("APP_URL") ?? "";
const RESEND = Deno.env.get("RESEND_API_KEY");
const FROM = Deno.env.get("MAIL_FROM") ?? "Tashkeel <no-reply@tashkeel.app>";
const WA_TOKEN = Deno.env.get("WHATSAPP_TOKEN");
const WA_PHONE = Deno.env.get("WHATSAPP_PHONE_ID");
const WA_TEMPLATE = Deno.env.get("WHATSAPP_TEMPLATE") ?? "lesson_reminder";
const WA_LANG = Deno.env.get("WHATSAPP_LANG") ?? "ar";

const esc = (s: string) => s.replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]!));

function emailHtml(name: string, body: string, room?: string) {
  const link = APP_URL ? `<p style="margin:28px 0 0"><a href="${esc(APP_URL)}" style="background:#c9a45c;color:#0b1730;padding:12px 22px;border-radius:10px;text-decoration:none;font-weight:700">افتح منصة تشكيل</a></p>` : "";
  return `<div dir="rtl" style="font-family:Cairo,Tahoma,sans-serif;background:#f7f3ea;padding:32px">
  <div style="max-width:560px;margin:auto;background:#fff;border-radius:16px;overflow:hidden;border:1px solid #e7e0d0">
    <div style="background:#0b1730;color:#f7f3ea;padding:22px 28px;font-size:26px;font-weight:800">تشكيل</div>
    <div style="padding:28px;color:#101a33;font-size:16px;line-height:1.8">
      <p style="margin:0 0 12px">مرحباً ${esc(name)}،</p>
      <p style="margin:0">${esc(body)}</p>
      ${room ? `<p style="margin:16px 0 0;color:#626b80">رقم الغرفة: <b dir="ltr">${esc(room)}</b></p>` : ""}
      ${link}
    </div>
  </div></div>`;
}

Deno.serve(async (req) => {
  // يُستدعى من pg_cron بسرّ محفوظ في Vault (dispatch_secret)
  const secret = req.headers.get("x-dispatch-secret") ?? "";
  const { data: ok } = secret ? await sb.rpc("check_dispatch_secret", { p: secret }) : { data: false };
  if (!ok) return new Response("forbidden", { status: 403 });

  const report = { email: 0, whatsapp: 0, errors: [] as string[] };

  // البريد
  if (RESEND) {
    const { data, error } = await sb.from("notifications")
      .select("id, body, lesson_id, profiles!inner(full_name, email), lessons(room)")
      .is("email_sent_at", null).contains("channels", ["email"])
      .order("created_at").limit(50);
    if (error) report.errors.push(error.message);
    for (const n of data ?? []) {
      const p = (n as any).profiles, room = (n as any).lessons?.room;
      const r = await fetch("https://api.resend.com/emails", {
        method: "POST",
        headers: { Authorization: `Bearer ${RESEND}`, "Content-Type": "application/json" },
        body: JSON.stringify({ from: FROM, to: p.email, subject: "تشكيل · " + n.body.slice(0, 60), html: emailHtml(p.full_name, n.body, room) }),
      });
      if (r.ok) { await sb.from("notifications").update({ email_sent_at: new Date().toISOString() }).eq("id", n.id); report.email++; }
      else report.errors.push(`email ${n.id}: ${r.status}`);
    }
  }

  // واتساب (قالب معتمد من Meta يحتوي متغيراً واحداً هو نص التذكير)
  if (WA_TOKEN && WA_PHONE) {
    const { data, error } = await sb.from("notifications")
      .select("id, body, profiles!inner(phone)")
      .is("whatsapp_sent_at", null).contains("channels", ["whatsapp"])
      .order("created_at").limit(50);
    if (error) report.errors.push(error.message);
    for (const n of data ?? []) {
      const phone = (n as any).profiles?.phone?.replace(/[^\d]/g, "");
      if (!phone) { await sb.from("notifications").update({ whatsapp_sent_at: new Date().toISOString() }).eq("id", n.id); continue; }
      const r = await fetch(`https://graph.facebook.com/v20.0/${WA_PHONE}/messages`, {
        method: "POST",
        headers: { Authorization: `Bearer ${WA_TOKEN}`, "Content-Type": "application/json" },
        body: JSON.stringify({
          messaging_product: "whatsapp", to: phone, type: "template",
          template: { name: WA_TEMPLATE, language: { code: WA_LANG }, components: [{ type: "body", parameters: [{ type: "text", text: n.body }] }] },
        }),
      });
      if (r.ok) { await sb.from("notifications").update({ whatsapp_sent_at: new Date().toISOString() }).eq("id", n.id); report.whatsapp++; }
      else report.errors.push(`whatsapp ${n.id}: ${r.status}`);
    }
  }

  return new Response(JSON.stringify(report), { headers: { "Content-Type": "application/json" } });
});
