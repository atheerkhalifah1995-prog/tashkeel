// انسخ هذا الملف باسم config.js وضع بيانات مشروعك من Supabase → Project Settings → API
// بدون config.js تعمل المنصة في الوضع التجريبي (البيانات في المتصفح فقط).
window.TASHKEEL_CONFIG = {
  supabaseUrl: "https://YOUR-PROJECT-REF.supabase.co",
  supabaseAnonKey: "YOUR-ANON-PUBLIC-KEY",
  // أظهر أزرار الحسابات التجريبية في نافذة الدخول (أوقفها في الإنتاج)
  demoLogins: false,
  demoPassword: "Tashkeel@2026",
  // خوادم TURN للاتصال خلف الشبكات المقيدة (اختياري)
  // iceServers: [{ urls: "stun:stun.l.google.com:19302" }, { urls: "turn:turn.example.com:3478", username: "u", credential: "p" }]
};
