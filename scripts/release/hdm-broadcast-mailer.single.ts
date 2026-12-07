// =====================================================================
// hdm-broadcast-mailer — גרסת קובץ יחיד לפריסה ידנית (נבנית אוטומטית מ-
//   supabase/functions/hdm-broadcast-mailer/index.ts + supabase/functions/_shared/broadcast.ts — אותו קוד בדיוק).
// לפרוס כ-index.ts יחיד, עם verify_jwt = false.
// =====================================================================
// =====================================================================
// חיים דרך מספרים — hdm-broadcast-mailer: שליחת הדיוור המרוכז מהתור דרך Brevo.
// שלוש דרכים להפעיל (נפרס עם --no-verify-jwt; כל דרך בודקת הרשאה בעצמה):
//   1. משימה מתוזמנת כל 5 דקות: כותרת x-hdm-cron = HDM_CRON_SECRET.
//   2. לוח הניהול (מיד אחרי "שליחה" / "מייל ניסיון"): Authorization: Bearer <התחברות המנהל> — נבדק בשרת (hdm_am_i_admin).
//   3. הסרה בלחיצה אחת (List-Unsubscribe-Post): POST ?unsubscribe=<אסימון> — מסיר רק את בעל האסימון.
// סודות (כבר קיימים בפרויקט): BREVO_API_KEY, MAIL_FROM, MAIL_REPLY_TO, HDM_CRON_SECRET. DRY_RUN=1 — לא שולח.
// =====================================================================
import { createClient } from 'npm:@supabase/supabase-js@2';

// ---------- broadcast.ts ----------
// =====================================================================
// חיים דרך מספרים — דיוור מרוכז: עיצוב המייל ושליחה מהתור (hdm_broadcast_recipients) דרך ה-API של Brevo.
// לב הלוגיקה, בלי Deno.serve — כדי שאפשר לבדוק אותו עם fetch ו-rpc מדומים.
// - בלי BREVO_API_KEY או MAIL_FROM: לא נוגעים בתור. DRY_RUN=1: לא שולחים ולא מסמנים.
// - מניעת כפילות: כל נמען נתפס (hdm_broadcast_claim_v3), ורגע לפני השליחה עובר אטומית ל-sending (hdm_broadcast_begin) —
//   שם נבדק שוב שהשליחה לא בוטלה ושהנמען לא הוסר. נמען ב-sending לא נשלח שוב לעולם.
// - רק 429 של Brevo (המייל לא התקבל) חוזר לתור. תקלת תקשורת / 5xx = לא ידוע אם נשלח → סופי, בלי שליחה חוזרת.
// - בכל מייל: כפתור כניסה לאפליקציה. הודעה שיווקית: גם קישור הסרה אישי + List-Unsubscribe (הסרה בלחיצה אחת).
// - הודעת שירות: בלי קישור הסרה משיווקי, עם שורת "הודעת שירות".
// =====================================================================
const BREVO_URL = 'https://api.brevo.com/v3/smtp/email';
const APP_URL = 'https://haimderechmisparim.com';
type Rpc = (fn: string, args: Record<string, unknown>) => Promise<{ data: unknown; error: { message: string } | null }>;
type BroadcastMail = {
  id: number; broadcast_id: number; is_test: boolean; kind: 'service' | 'marketing'; to_email: string; subject: string; body_text: string;
  unsub_token: string | null;   // רק בהודעה שיווקית
};

const esc = (s: string) => String(s ?? '').replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c] as string);

function unsubscribeUrl(token: string): string {
  return APP_URL + '/?unsubscribe=' + encodeURIComponent(token);
}

// אותו עיצוב בדיוק משמש גם לתצוגה המקדימה בלוח הניהול (hdmBcHtml ב-staging.html — נבדק שהם זהים)
function broadcastHtml(subject: string, text: string, unsubUrl: string, kind = 'marketing'): string {
  const paras = String(text ?? '').replace(/\r/g, '').trim().split(/\n{2,}/).map((p) => p.trim()).filter(Boolean);
  const body = paras.map((p) => {
    let h = esc(p).replace(/\n/g, '<br>');
    h = h.replace(/(https?:\/\/[^\s<]+[^\s<.,!?;:)])/g, '<a href="$1" style="color:#F2D59A;text-decoration:underline" dir="ltr">$1</a>');
    return '<p style="margin:0 0 16px 0">' + h + '</p>';
  }).join('');
  return '<!doctype html><html lang="he" dir="rtl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">'
    + '<title>' + esc(subject) + '</title></head>'
    + '<body style="margin:0;padding:0;background:#0d0b1e">'
    + '<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="background:#0d0b1e"><tr><td align="center" style="padding:24px 12px">'
    + '<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="max-width:560px;background:#16132b;border:1px solid #C9974A;border-radius:16px">'
    + '<tr><td dir="rtl" align="center" style="padding:26px 22px 6px 22px;font-family:Arial,Helvetica,sans-serif;font-size:24px;font-weight:bold;color:#F2D59A">✦ חיים דרך מספרים ✦</td></tr>'
    + '<tr><td dir="rtl" align="center" style="padding:0 22px 14px 22px;font-family:Arial,Helvetica,sans-serif;font-size:13px;color:#C9B99A">אהבה היא לא מקרית</td></tr>'
    + '<tr><td style="padding:0 22px"><div style="height:1px;background:#C9974A;opacity:.5"></div></td></tr>'
    + '<tr><td dir="rtl" style="padding:20px 22px 6px 22px;text-align:right;font-family:Arial,Helvetica,sans-serif;font-size:17px;line-height:1.75;color:#F2EADF">' + body + '</td></tr>'
    + '<tr><td align="center" style="padding:6px 22px 26px 22px">'
    + '<a href="' + APP_URL + '" style="display:inline-block;background:#994F69;color:#ffffff;font-family:Arial,Helvetica,sans-serif;font-size:17px;font-weight:bold;'
    + 'text-decoration:none;padding:14px 34px;border-radius:28px;border:1px solid #E2B769">כניסה לאפליקציה</a></td></tr>'
    + '<tr><td dir="rtl" style="padding:14px 22px 22px 22px;text-align:right;font-family:Arial,Helvetica,sans-serif;font-size:12px;line-height:1.7;color:#A99F92;border-top:1px solid #3a3352">'
    + (kind === 'service'
      ? 'הודעת שירות זו נשלחה אליך כמשתמש/ת רשום/ה באפליקציה „חיים דרך מספרים”.'
      : 'קיבלת את המייל הזה כי אישרת לקבל עדכונים במייל מ„חיים דרך מספרים”. '
        + '<a href="' + esc(unsubUrl) + '" style="color:#F2D59A;text-decoration:underline">להסרה מרשימת הדיוור</a>')
    + ' · life.through.numbers333@gmail.com</td></tr>'
    + '</table></td></tr></table></body></html>';
}

function broadcastText(text: string, unsubUrl: string, kind = 'marketing'): string {
  return String(text ?? '').trim() + '\n\n—\nכניסה לאפליקציה: ' + APP_URL + '\n'
    + (kind === 'service' ? 'הודעת שירות למשתמשים רשומים באפליקציה „חיים דרך מספרים”.\n' : 'להסרה מרשימת הדיוור: ' + unsubUrl + '\n');
}

function brevoBroadcastBody(m: BroadcastMail, from: string, replyTo: string, oneClickUrl: string) {
  const service = m.kind === 'service';
  if (!service && !m.unsub_token) throw new Error('marketing without unsubscribe token');
  const unsub = service ? '' : unsubscribeUrl(m.unsub_token as string);
  const b: Record<string, unknown> = {
    sender: { name: 'חיים דרך מספרים', email: from },
    to: [{ email: m.to_email }],
    subject: m.subject,
    textContent: broadcastText(m.body_text, unsub, m.kind),
    htmlContent: broadcastHtml(m.subject, m.body_text, unsub, m.kind),
    tags: [m.is_test ? 'hdm-broadcast-test' : (service ? 'hdm-service' : 'hdm-broadcast'), 'hdm-broadcast-' + m.broadcast_id],
    headers: service
      ? { 'X-Mailin-custom': 'hdm_broadcast:' + m.broadcast_id }
      : {
        'List-Unsubscribe': '<' + oneClickUrl + '?unsubscribe=' + encodeURIComponent(m.unsub_token as string) + '>, <mailto:' + (replyTo || from) + '?subject=unsubscribe>',
        'List-Unsubscribe-Post': 'List-Unsubscribe=One-Click',
        'X-Mailin-custom': 'hdm_broadcast:' + m.broadcast_id,
      },
  };
  if (replyTo) b.replyTo = { email: replyTo };
  return b;
}

async function sendBroadcastQueue(env: (k: string) => string, rpc: Rpc, fetchFn: typeof fetch, limit = 25) {
  const key = env('BREVO_API_KEY'), from = env('MAIL_FROM');
  if (!key || !from) return { skipped: 'not_configured' };
  if (env('DRY_RUN') === '1') return { skipped: 'dry_run' };
  const oneClick = env('SUPABASE_URL').replace(/\/$/, '') + '/functions/v1/hdm-broadcast-mailer';
  const { data, error } = await rpc('hdm_broadcast_claim_v3', { p_limit: limit });
  if (error) throw new Error('claim: ' + error.message);
  const list = (data ?? []) as BroadcastMail[];
  let sent = 0, failed = 0, deferred = 0, skipped = 0, stop = false;
  for (const m of list) {
    if (stop) {   // הריצה נעצרה (429 / תקלה): מי שעוד לא התחיל — חוזר לתור, לא נשלח
      await rpcRetry(rpc, 'hdm_broadcast_release', { p_id: m.id }); deferred++; continue;
    }
    let payload: string;
    try { payload = JSON.stringify(brevoBroadcastBody(m, from, env('MAIL_REPLY_TO'), oneClick)); }
    catch (_e) { await rpcRetry(rpc, 'hdm_broadcast_release', { p_id: m.id }); skipped++; continue; }   // שיווקי בלי קישור הסרה — לא נשלח
    // רגע לפני השליחה: אטומית pending → sending, ורק אם השליחה לא בוטלה והנמען עדיין מאשר דיוור
    const go = await rpc('hdm_broadcast_begin', { p_id: m.id });
    if (go.error) { await rpcRetry(rpc, 'hdm_broadcast_release', { p_id: m.id }); deferred++; stop = true; continue; }
    if (go.data !== true) { skipped++; continue; }
    let ok = false, err = '', retry = false;
    try {
      const r = await fetchFn(BREVO_URL, {
        method: 'POST',
        headers: { 'api-key': key, 'content-type': 'application/json', accept: 'application/json' },
        body: payload,
        signal: AbortSignal.timeout(20000),
      });
      ok = r.ok;
      if (!ok) {
        // רק 429 = Brevo לא קיבל את המייל → מותר לנסות שוב. 5xx = לא ידוע אם נשלח → סופי (בלי כפילות).
        retry = r.status === 429;
        err = 'brevo ' + r.status + (r.status >= 500 ? ' (unknown if delivered; not resent)' : '');
      }
      await r.body?.cancel();
    } catch (e) {
      // תקלת תקשורת / זמן תם: ייתכן ש-Brevo כבר קיבל — לא שולחים שוב לעולם
      err = 'network (unknown if delivered; not resent): ' + String(e).slice(0, 120);
    }
    await rpcRetry(rpc, 'hdm_broadcast_done', { p_id: m.id, p_ok: ok, p_error: ok ? null : err, p_retry: retry });
    if (ok) sent++;
    else { failed += retry ? 0 : 1; if (retry) deferred++; if (retry || /network|brevo 5/.test(err)) stop = true; }
  }
  return { claimed: list.length, sent, failed, deferred, skipped };
}

async function rpcRetry(rpc: Rpc, fn: string, args: Record<string, unknown>) {
  for (let i = 0; i < 3; i++) {
    const { error } = await rpc(fn, args);
    if (!error) return;
    console.error(fn + ' failed', args.p_id, i, error.message);
  }
}

// ---------- index.ts ----------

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
