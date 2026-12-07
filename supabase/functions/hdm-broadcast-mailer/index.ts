// =====================================================================
// חיים דרך מספרים — hdm-broadcast-mailer: שליחת הדיוור המרוכז מהתור דרך Brevo.
// שלוש דרכים להפעיל (נפרס עם --no-verify-jwt; כל דרך בודקת הרשאה בעצמה):
//   1. משימה מתוזמנת כל 5 דקות: כותרת x-hdm-cron = HDM_CRON_SECRET.
//   2. לוח הניהול (מיד אחרי "שליחה" / "מייל ניסיון"): Authorization: Bearer <התחברות המנהל> — נבדק בשרת (hdm_am_i_admin).
//   3. הסרה בלחיצה אחת (List-Unsubscribe-Post): POST ?unsubscribe=<אסימון> — מסיר רק את בעל האסימון.
// סודות (כבר קיימים בפרויקט): BREVO_API_KEY, MAIL_FROM, MAIL_REPLY_TO, HDM_CRON_SECRET. DRY_RUN=1 — לא שולח.
// =====================================================================
import { createClient } from 'npm:@supabase/supabase-js@2';
import { sendBroadcastQueue, type Rpc } from '../_shared/broadcast.ts';

const env = (k: string) => Deno.env.get(k) ?? '';
// השוואה בזמן קבוע (סוד המשימה המתוזמנת)
function safeEqual(a: string, b: string): boolean {
  const x = new TextEncoder().encode(a), y = new TextEncoder().encode(b);
  let d = x.length ^ y.length;
  for (let i = 0; i < Math.max(x.length, y.length); i++) d |= (x[i] ?? 0) ^ (y[i] ?? 0);
  return d === 0;
}
const sb = createClient(env('SUPABASE_URL'), env('SUPABASE_SERVICE_ROLE_KEY'), { auth: { persistSession: false } });
const ORIGINS = ['https://haimderechmisparim.com', 'https://www.haimderechmisparim.com', 'https://haim-derech-misparim.pages.dev',
  'https://shmulikhavivi-design.github.io'];
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

function cors(req: Request): Record<string, string> {
  const o = req.headers.get('origin') ?? '';
  const ok = ORIGINS.includes(o) || /^http:\/\/127\.0\.0\.1:\d+$/.test(o) || /^https:\/\/raw\.githack\.com$/.test(o);
  return ok ? { 'access-control-allow-origin': o, 'access-control-allow-headers': 'authorization, content-type, apikey, x-client-info',
                'access-control-allow-methods': 'POST, OPTIONS', vary: 'origin' } : {};
}
const out = (req: Request, b: unknown, s = 200) =>
  new Response(JSON.stringify(b), { status: s, headers: { 'content-type': 'application/json', ...cors(req) } });

const rpc: Rpc = async (fn, args) => {
  const { data, error } = await sb.rpc(fn, args);
  return { data, error: error ? { message: error.message } : null };
};

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response(null, { status: 204, headers: cors(req) });
  const url = new URL(req.url);

  // 3. הסרה בלחיצה אחת
  const tok = url.searchParams.get('unsubscribe');
  if (tok !== null) {
    if (req.method !== 'POST') return out(req, { error: 'method' }, 405);
    if (!UUID.test(tok)) return out(req, { ok: false }, 400);
    const { data, error } = await sb.rpc('hdm_marketing_unsubscribe', { p_token: tok, p_source: 'one_click' });
    return error ? out(req, { error: 'failed' }, 500) : out(req, { ok: data === true });
  }
  if (req.method !== 'POST') return out(req, { error: 'method' }, 405);

  // 1. משימה מתוזמנת
  const secret = env('HDM_CRON_SECRET');
  const cron = !!secret && secret.length >= 32 && safeEqual(req.headers.get('x-hdm-cron') ?? '', secret);
  if (!cron) {
    // 2. מנהל מחובר
    const auth = req.headers.get('authorization') ?? '';
    if (!/^Bearer\s+\S+$/.test(auth)) return out(req, { error: 'auth' }, 401);
    const anonKey = env('SUPABASE_ANON_KEY');
    const userSb = createClient(env('SUPABASE_URL'), anonKey, { auth: { persistSession: false }, global: { headers: { Authorization: auth } } });
    const { data: isAdmin, error } = await userSb.rpc('hdm_am_i_admin');
    if (error || isAdmin !== true) return out(req, { error: 'auth' }, 403);
  }
  try {
    return out(req, await sendBroadcastQueue(env, rpc, fetch, cron ? 25 : 10));
  } catch (e) {
    console.error('broadcast', String(e).slice(0, 200));
    return out(req, { error: 'failed' }, 500);
  }
});
