// تشكيل · إرسال التنبيهات: إشعارات الهاتف (Web Push) + البريد (Resend) + واتساب (Cloud API)
// تُستدعى فوراً عند إنشاء أي تنبيه (Trigger + pg_net)، وكل دقيقة احتياطياً من pg_cron.
// تُنشر مع verify_jwt=false وتتحقق بسرّ dispatch_secret المحفوظ في Vault.
// مفاتيح VAPID ورابط المنصة تُقرأ من قاعدة البيانات (get_push_config).
// أسرار اختيارية للدالة: RESEND_API_KEY, MAIL_FROM, WHATSAPP_TOKEN, WHATSAPP_PHONE_ID, WHATSAPP_TEMPLATE, WHATSAPP_LANG
import { createClient } from "npm:@supabase/supabase-js@2.45.4";
import webpush from "npm:web-push@3.6.7";

const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false } });
const RESEND = Deno.env.get("RESEND_API_KEY");
const FROM = Deno.env.get("MAIL_FROM") ?? "Tashkeel <no-reply@tashkeel.app>";
const WA_TOKEN = Deno.env.get("WHATSAPP_TOKEN");
const WA_PHONE = Deno.env.get("WHATSAPP_PHONE_ID");
const WA_TEMPLATE = Deno.env.get("WHATSAPP_TEMPLATE") ?? "lesson_reminder";
const WA_LANG = Deno.env.get("WHATSAPP_LANG") ?? "ar";

const esc = (s: string) => s.replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]!));
const TITLES: Record<string, string> = { remind: "تذكير بالدرس", day: "درس اليوم", confirm: "تأكيد الحجز", cancel: "إلغاء درس", pay: "الباقة والرصيد", info: "تشكيل" };

function emailHtml(name: string, body: string, appUrl: string, room?: string) {
  const link = appUrl ? `<p style="margin:28px 0 0"><a href="${esc(appUrl)}" style="background:#c9a45c;color:#0b1730;padding:12px 22px;border-radius:10px;text-decoration:none;font-weight:700">افتح منصة تشكيل</a></p>` : "";
  return `<div dir="rtl" style="font-family:Cairo,Tahoma,sans-serif;background:#f7f3ea;padding:32px">
  <div style="max-width:560px;margin:auto;background:#fff;border-radius:16px;overflow:hidden;border:1px solid #e7e0d0">
    <div style="background:#0b1730;color:#f7f3ea;padding:22px 28px;font-size:26px;font-weight:800">تشكيل</div>
    <div style="padding:28px;color:#101a33;font-size:16px;line-height:1.8">
      <p style="margin:0 0 12px">مرحباً ${esc(name)}،</p><p style="margin:0">${esc(body)}</p>
      ${room ? `<p style="margin:16px 0 0;color:#626b80">رقم الغرفة: <b dir="ltr">${esc(room)}</b></p>` : ""}${link}
    </div></div></div>`;
}

Deno.serve(async (req) => {
  const secret = req.headers.get("x-dispatch-secret") ?? "";
  const { data: ok } = secret ? await sb.rpc("check_dispatch_secret", { p: secret }) : { data: false };
  if (!ok) return new Response("forbidden", { status: 403 });

  const report = { push: 0, push_failed: 0, email: 0, whatsapp: 0, errors: [] as string[] };
  const { data: cfg } = await sb.rpc("get_push_config");
  const appUrl: string = cfg?.app_url ?? "";

  // 1) إشعارات الهاتف
  if (cfg?.public && cfg?.private) {
    webpush.setVapidDetails(cfg.subject, cfg.public, cfg.private);
    const { data: rows, error } = await sb.rpc("claim_notifications", { p_channel: "push", p_limit: 100 });
    if (error) report.errors.push(error.message);
    const users = [...new Set((rows ?? []).map((r: any) => r.user_id))];
    const { data: subs } = users.length
      ? await sb.from("push_subscriptions").select("id,user_id,endpoint,p256dh,auth").in("user_id", users)
      : { data: [] as any[] };
    for (const n of rows ?? []) {
      const target = appUrl + "#" + (n.role === "admin" ? "admin" : n.role === "teacher" ? "teacher" : "student");
      const payload = JSON.stringify({ title: TITLES[n.type] ?? "تشكيل", body: n.body, url: target, tag: n.lesson_id ? "lesson-" + n.lesson_id + "-" + n.type : "n-" + n.id, lessonId: n.lesson_id });
      for (const s of (subs ?? []).filter((x: any) => x.user_id === n.user_id)) {
        try {
          await webpush.sendNotification({ endpoint: s.endpoint, keys: { p256dh: s.p256dh, auth: s.auth } }, payload, { TTL: 3600, urgency: n.type === "remind" ? "high" : "normal" });
          report.push++;
          await sb.from("push_subscriptions").update({ last_used_at: new Date().toISOString() }).eq("id", s.id);
        } catch (e: any) {
          report.push_failed++;
          if (e?.statusCode === 404 || e?.statusCode === 410) await sb.from("push_subscriptions").delete().eq("id", s.id);
          else report.errors.push(`push ${s.id}: ${e?.statusCode ?? e?.message}`);
        }
      }
    }
  }

  // 2) البريد
  if (RESEND) {
    const { data: rows, error } = await sb.rpc("claim_notifications", { p_channel: "email", p_limit: 50 });
    if (error) report.errors.push(error.message);
    for (const n of rows ?? []) {
      const r = await fetch("https://api.resend.com/emails", {
        method: "POST",
        headers: { Authorization: `Bearer ${RESEND}`, "Content-Type": "application/json" },
        body: JSON.stringify({ from: FROM, to: n.email, subject: "تشكيل · " + n.body.slice(0, 60), html: emailHtml(n.full_name, n.body, appUrl, n.room) }),
      });
      if (r.ok) report.email++;
      else { report.errors.push(`email ${n.id}: ${r.status}`); await sb.rpc("unclaim_notification", { p_id: n.id, p_channel: "email" }); }
    }
  }

  // 3) واتساب (قالب معتمد من Meta بمتغير واحد)
  if (WA_TOKEN && WA_PHONE) {
    const { data: rows, error } = await sb.rpc("claim_notifications", { p_channel: "whatsapp", p_limit: 50 });
    if (error) report.errors.push(error.message);
    for (const n of rows ?? []) {
      const phone = (n.phone ?? "").replace(/[^\d]/g, "");
      if (!phone) continue;
      const r = await fetch(`https://graph.facebook.com/v20.0/${WA_PHONE}/messages`, {
        method: "POST",
        headers: { Authorization: `Bearer ${WA_TOKEN}`, "Content-Type": "application/json" },
        body: JSON.stringify({ messaging_product: "whatsapp", to: phone, type: "template",
          template: { name: WA_TEMPLATE, language: { code: WA_LANG }, components: [{ type: "body", parameters: [{ type: "text", text: n.body }] }] } }),
      });
      if (r.ok) report.whatsapp++;
      else { report.errors.push(`whatsapp ${n.id}: ${r.status}`); await sb.rpc("unclaim_notification", { p_id: n.id, p_channel: "whatsapp" }); }
    }
  }

  return new Response(JSON.stringify(report), { headers: { "Content-Type": "application/json" } });
});
