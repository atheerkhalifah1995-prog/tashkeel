// تشكيل · بيانات خادم TURN للمستخدمين المسجّلين فقط (مفتاح المزوّد يبقى في Vault)
// Vault: turn_api_key + turn_api_url (Metered/Open Relay)، أو turn_static_json (قائمة iceServers جاهزة)
import { createClient } from "npm:@supabase/supabase-js@2.45.4";
const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false } });
const cors = { "Access-Control-Allow-Origin": "*", "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type", "Access-Control-Allow-Methods": "POST, OPTIONS" };
let cache: { t: number; v: unknown[] } | null = null;
Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  // للمستخدمين المسجّلين فقط
  const jwt = (req.headers.get("Authorization") ?? "").replace(/^Bearer\s+/i, "");
  const { data: { user } } = await sb.auth.getUser(jwt);
  if (!user) return new Response(JSON.stringify({ iceServers: [] }), { status: 401, headers: { ...cors, "Content-Type": "application/json" } });
  let iceServers: unknown[] = [];
  try {
    if (cache && cache.t > Date.now() - 10 * 60e3) iceServers = cache.v;
    else {
      const { data: cfg } = await sb.rpc("get_turn_config");
      if (cfg?.static) iceServers = JSON.parse(cfg.static);
      else if (cfg?.key && cfg?.url) {
        const r = await fetch(cfg.url + (cfg.url.includes("?") ? "&" : "?") + "apiKey=" + encodeURIComponent(cfg.key));
        if (r.ok) iceServers = await r.json();
      }
      if (iceServers.length) cache = { t: Date.now(), v: iceServers };
    }
  } catch (_) { /* قائمة فارغة: يعمل الاتصال بـ STUN فقط */ }
  return new Response(JSON.stringify({ iceServers }), { headers: { ...cors, "Content-Type": "application/json" } });
});
