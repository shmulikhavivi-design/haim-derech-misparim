# PR #51 — הוראות פריסה ל-Production: מערכת שליחת מיילים (Brevo) מלוח הניהול

**מסמך להעברה ל-ChatGPT.** ביצוע דרך החיבור הקיים ל-Supabase Production, בלי טוקן חדש.
פרויקט: **Haim Derech Misparim** (`qtspzigjlbtckqfyaubp`). לא להריץ על Staging (`ousepgdvzammgkxkweze`).
**להתחיל רק אחרי ש-PR #50 (🎯 בחינם) הושלם ואומת**, ורק באישור מפורש של הבעלים.

## כללים
- ⛔ **שום מייל לא נשלח ללקוחות בתהליך הזה.** ההתקנה יוצרת רק טבלאות, פונקציות וטיוטה. שליחה אפשרית רק מלוח הניהול, בידי מנהל, אחרי אישור סופי.
- המייל הראשון ("❤️ מתנה חדשה…") נשמר **כטיוטה בלבד**.
- אף משתמש לא מאושר לדיוור בהתחלה (ברירת מחדל: לא). מקבלים דיוור רק משתמשים שסימנו בעצמם בהגדרות "אני מאשר/ת לקבל… במייל".
- הסודות כבר קיימים בפרויקט (משמשים את hdm-billing-worker): `BREVO_API_KEY`, `MAIL_FROM`, `MAIL_REPLY_TO`, `HDM_CRON_SECRET`. **לא ליצור, לא לשנות ולא להציג אותם.**
- SQL: להריץ כל קטע כמות שהוא, בשאילתה אחת, דרך **execute_sql** (לא apply_migration). לא לשנות שום שורה.
- בכל ⛔ / שגיאה — לעצור, לא להמשיך, ולהחזיר את התוצאה.

## הסדר
1. בדיקה מקדימה (קריאה בלבד)
2. פריסת הפונקציה `hdm-broadcast-mailer`
3. התקנת ה-SQL
4. אימות
5. Claude בודק מבחוץ; פרסום האפליקציה (מיזוג PR #50 ו-#51) רק באישור הבעלים

---

## שלב 1 — בדיקה מקדימה (קריאה בלבד)

```sql
select
  to_regclass('public.hdm_release_marker') is not null and to_regclass('public.hdm_staging_marker') is null as is_production,
  to_regclass('public.hdm_broadcasts') is null                              as not_installed_yet,
  (select count(*) from public.hdm_admins)                                  as admins,
  to_regprocedure('public.hdm_am_i_admin()') is not null                    as admin_fn,
  to_regprocedure('public.hdm_admin_is_test(uuid,text)') is not null        as admin_test_fn,
  exists (select 1 from vault.decrypted_secrets where name = 'hdm_cron_secret' and length(decrypted_secret) >= 32) as cron_secret_ok,
  (select string_agg(plan||':'||price_agorot||':'||can_target||':'||can_chat, ' | ' order by sort_order) from public.hdm_plans) as plans,
  (select count(*) from public.hdm_subscriptions where source='manual' and plan='plus' and current_period_end is null and status='active') as manual_plus,
  (select md5(coalesce(string_agg(to_jsonb(s)::text, ',' order by s.profile_id), '')) from public.hdm_subscriptions s) as subs_md5,
  (select count(*) from auth.users) as users;
```
ובנוסף:
```sql
select jobname, schedule, active from cron.job order by jobname;
```

**צפוי:** `is_production`, `not_installed_yet`, `admin_fn`, `admin_test_fn`, `cron_secret_ok` = `true`; `admins` ≥ 1;
`plans` = `free:0:true:false | basic:2990:true:true | plus:4890:true:true | vip:7990:true:true` (כלומר PR #50 כבר הוחל).
לרשום בצד `manual_plus`, `subs_md5`, `users` להשוואה. אם משהו אחר — לעצור.

ובנוסף ברשימת הפונקציות (list edge functions): לוודא ש-`hdm-billing-worker` קיימת (= הסודות של Brevo קיימים), ושעדיין אין `hdm-broadcast-mailer`.

---

## שלב 2 — פריסת הפונקציה `hdm-broadcast-mailer`

- שם: **`hdm-broadcast-mailer`**
- **verify_jwt = false** (חובה: הפונקציה בודקת הרשאה בעצמה — סוד המשימה המתוזמנת, או שהמחובר הוא מנהל לפי `hdm_am_i_admin`, או אסימון הסרה אישי).
- קובץ אחד: `index.ts` — התוכן המלא למטה, בלי שינויים. (נבנה אוטומטית מקוד ה-PR ונבדק ב-GitHub: בדיקת טיפוסים + 8 בדיקות יחידה.)
- הפריסה לא שולחת כלום: התור ריק, ושליחה קורית רק אחרי פעולת מנהל.

```ts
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
// - מניעת כפילות: כל נמען נתפס בשרת (hdm_broadcast_claim) לפני השליחה, ומסומן אחרי (hdm_broadcast_done).
// - מגבלת קצב של Brevo (429) / תקלת שרת (5xx) / רשת: הנמען חוזר לתור בלי לנצל ניסיון, והריצה נעצרת.
// - בכל מייל: כפתור כניסה לאפליקציה, קישור הסרה אישי, וכותרות List-Unsubscribe (הסרה בלחיצה אחת).
// =====================================================================
const BREVO_URL = 'https://api.brevo.com/v3/smtp/email';
const APP_URL = 'https://haimderechmisparim.com';
type Rpc = (fn: string, args: Record<string, unknown>) => Promise<{ data: unknown; error: { message: string } | null }>;
type BroadcastMail = {
  id: number; broadcast_id: number; is_test: boolean; to_email: string; subject: string; body_text: string; unsub_token: string;
};

const esc = (s: string) => String(s ?? '').replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c] as string);

function unsubscribeUrl(token: string): string {
  return APP_URL + '/?unsubscribe=' + encodeURIComponent(token);
}

// אותו עיצוב בדיוק משמש גם לתצוגה המקדימה בלוח הניהול (hdmBcHtml ב-staging.html — נבדק שהם זהים)
function broadcastHtml(subject: string, text: string, unsubUrl: string): string {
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
    + 'קיבלת את המייל הזה כי אישרת לקבל עדכונים במייל מ„חיים דרך מספרים”. '
    + '<a href="' + esc(unsubUrl) + '" style="color:#F2D59A;text-decoration:underline">להסרה מרשימת הדיוור</a>'
    + ' · life.through.numbers333@gmail.com</td></tr>'
    + '</table></td></tr></table></body></html>';
}

function broadcastText(text: string, unsubUrl: string): string {
  return String(text ?? '').trim() + '\n\n—\nכניסה לאפליקציה: ' + APP_URL + '\nלהסרה מרשימת הדיוור: ' + unsubUrl + '\n';
}

function brevoBroadcastBody(m: BroadcastMail, from: string, replyTo: string, oneClickUrl: string) {
  const unsub = unsubscribeUrl(m.unsub_token);
  const b: Record<string, unknown> = {
    sender: { name: 'חיים דרך מספרים', email: from },
    to: [{ email: m.to_email }],
    subject: m.subject,
    textContent: broadcastText(m.body_text, unsub),
    htmlContent: broadcastHtml(m.subject, m.body_text, unsub),
    tags: [m.is_test ? 'hdm-broadcast-test' : 'hdm-broadcast', 'hdm-broadcast-' + m.broadcast_id],
    headers: {
      'List-Unsubscribe': '<' + oneClickUrl + '?unsubscribe=' + encodeURIComponent(m.unsub_token) + '>, <mailto:' + (replyTo || from) + '?subject=unsubscribe>',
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
  const { data, error } = await rpc('hdm_broadcast_claim', { p_limit: limit });
  if (error) throw new Error('claim: ' + error.message);
  const list = (data ?? []) as BroadcastMail[];
  let sent = 0, failed = 0, deferred = 0, stop = false;
  for (const m of list) {
    if (stop) {   // אחרי 429 / תקלת שרת — לא ממשיכים לנסות ברצף; מחזירים לתור
      await markDone(rpc, m.id, false, 'deferred', true); deferred++; continue;
    }
    let ok = false, err = '', retry = false;
    try {
      const r = await fetchFn(BREVO_URL, {
        method: 'POST',
        headers: { 'api-key': key, 'content-type': 'application/json', accept: 'application/json' },
        body: JSON.stringify(brevoBroadcastBody(m, from, env('MAIL_REPLY_TO'), oneClick)),
        signal: AbortSignal.timeout(20000),
      });
      ok = r.ok;
      if (!ok) { err = 'brevo ' + r.status; retry = r.status === 429 || r.status >= 500; }
      await r.body?.cancel();
    } catch (e) { err = 'network: ' + String(e).slice(0, 150); retry = true; }
    await markDone(rpc, m.id, ok, ok ? null : err, retry);
    if (ok) sent++; else if (retry) { deferred++; stop = true; } else failed++;
  }
  return { claimed: list.length, sent, failed, deferred };
}

async function markDone(rpc: Rpc, id: number, ok: boolean, err: string | null, retry: boolean) {
  for (let i = 0; i < 3; i++) {
    const { error } = await rpc('hdm_broadcast_done', { p_id: id, p_ok: ok, p_error: err, p_retry: retry });
    if (!error) return;
    console.error('broadcast done failed', id, i, error.message);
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
```

**בדיקה מיד אחרי הפריסה:** הפונקציה מופיעה ברשימה, סטטוס ACTIVE, `verify_jwt: false`. (Claude יבדוק גם מבחוץ שבקשה בלי הרשאה מקבלת 401.)

---

## שלב 3 — התקנת ה-SQL (הקובץ `supabase/production/26_production_broadcast.sql` מ-PR #51, מילה במילה)

מוסיף רק טבלאות ופונקציות **חדשות**: הסכמה לדיוור והסרה, טיוטות ושליחות, נמען אחד לכל משתמש בכל שליחה (מונע כפילויות), מגבלה יומית 250 (מתחת ל-300 של Brevo), פונקציות מנהל בלבד, טיוטה ראשונה, ומשימה מתוזמנת כל 5 דקות.
לא משנה מנויים, Plus ידני, מסלולים, משתמשים, פרופילים או שיחות — ונעצר בלי לשמור כלום אם משהו כזה משתנה. הרצה חוזרת נעצרת ("כבר מותקנת").

```sql
-- =====================================================================
-- חיים דרך מספרים — דיוור מרוכז מלוח הניהול (בקשת הבעלים 7.12.2026).
-- אותו קובץ בדיוק רץ ב-Staging (53_staging_broadcast.sql) ואחר כך ב-Production.
--
-- מה נוסף (רק טבלאות ופונקציות חדשות — שום טבלה קיימת לא משתנה):
--   • hdm_marketing_prefs        — הסכמה לדיוור לכל משתמש (ברירת מחדל: אין הסכמה), מועד ההסכמה/ההסרה, אסימון הסרה אישי.
--   • hdm_broadcasts             — טיוטות ושליחות (כותרת, תוכן, קהל, סטטוס, מועדים).
--   • hdm_broadcast_recipients   — נמען אחד לכל משתמש בכל שליחה (מונע שליחה כפולה), סטטוס לכל נמען.
--   • hdm_broadcast_settings     — מגבלת שליחה יומית (ברירת מחדל 250 — מתחת למגבלת 300 ביום של Brevo בחינם).
--   • פונקציות מנהל (רק hdm_admins): ספירת נמענים, טיוטה, ניסיון לכתובת של המנהל, שליחה עם אישור מספר הנמענים, ביטול, היסטוריה.
--   • פונקציות משתמש: מצב ההסכמה שלי / שינוי ההסכמה; הסרה לפי אסימון (גם בלי התחברות — מהקישור במייל).
--   • פונקציות לשולח (service_role בלבד): תפיסת נמענים לשליחה וסימון תוצאה.
--   • טיוטה ראשונה: "❤️ מתנה חדשה…" — טיוטה בלבד, לא נשלחת.
--   • משימה מתוזמנת (כל 5 דקות) לפונקציה hdm-broadcast-mailer — רק אם pg_cron והסוד hdm_cron_secret קיימים.
-- מי מקבל: רק משתמש שאישר דיוור בעצמו, עם מייל מאומת, חשבון ופרופיל קיימים, לא חסום גיל, לא משתמש בדיקה,
-- ושלא הסיר את עצמו. הסרה אחרי שהשליחה התחילה — המייל לא יישלח אליו.
-- מה לא משתנה: מנויים, חיובים, Plus ידני, מסלולים, הרשאות משתמשים, פרופילים, שיחות.
-- "הכול או כלום". הרצה חוזרת נעצרת בלי לשנות דבר.
-- ביטול מלא (אם יידרש): select cron.unschedule('hdm-broadcast-mailer'); drop table public.hdm_broadcast_recipients, public.hdm_broadcasts,
--   public.hdm_broadcast_settings, public.hdm_marketing_prefs cascade; ואת הפונקציות hdm_marketing_* / hdm_admin_broadcast_* / hdm_broadcast_*.
-- =====================================================================
begin;
do $$ begin
  if to_regclass('public.hdm_plans') is null or to_regclass('public.hdm_accounts') is null
     or (to_regclass('public.hdm_release_marker') is null and to_regclass('public.hdm_staging_marker') is null) then
    raise exception 'עצירה: זה לא מסד מאובטח של האפליקציה. שום דבר לא שונה.';
  end if;
  if to_regprocedure('public.hdm_am_i_admin()') is null or to_regclass('public.hdm_admins') is null then
    raise exception 'עצירה: לוח הניהול (hdm_admins) לא מותקן. שום דבר לא שונה.';
  end if;
  if to_regclass('public.hdm_broadcasts') is not null then
    raise exception 'עצירה: מערכת הדיוור כבר מותקנת. שום דבר לא שונה.';
  end if;
end $$;
create temp table hdm_bc_pre on commit drop as select
  (select count(*) from auth.users) u, (select count(*) from public.docs) d,
  (select md5(coalesce(string_agg(to_jsonb(s)::text, ',' order by s.profile_id), '')) from public.hdm_subscriptions s) s,
  (select md5(coalesce(string_agg(to_jsonb(p)::text, ',' order by p.plan), '')) from public.hdm_plans p) p,
  (select count(*) from public.hdm_admins) a;

-- ---------------------------------------------------------------------
-- 1. טבלאות
-- ---------------------------------------------------------------------
create table public.hdm_marketing_prefs (
  user_id       uuid primary key references auth.users(id) on delete cascade,
  opted_in      boolean not null default false,
  opted_in_at   timestamptz,
  opted_out_at  timestamptz,
  source        text,                                  -- settings / unsubscribe_link / one_click
  consent_text  text,                                  -- נוסח ההסכמה שאושר
  unsub_token   uuid not null unique default gen_random_uuid(),
  updated_at    timestamptz not null default now()
);
create table public.hdm_broadcasts (
  id           bigint generated always as identity primary key,
  subject      text not null check (length(btrim(subject)) between 1 and 150),
  body_text    text not null check (length(btrim(body_text)) between 1 and 5000),
  audience     text not null default 'all' check (audience in ('all', 'free', 'basic', 'plus', 'vip')),
  status       text not null default 'draft' check (status in ('draft', 'sending', 'sent', 'partial', 'canceled')),
  created_by   uuid,
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now(),
  queued_at    timestamptz,
  queued_by    uuid,
  finished_at  timestamptz,
  recipients   int not null default 0,
  last_test_at timestamptz
);
create table public.hdm_broadcast_recipients (
  id           bigint generated always as identity primary key,
  broadcast_id bigint not null references public.hdm_broadcasts(id) on delete cascade,
  user_id      uuid not null,
  is_test      boolean not null default false,
  status       text not null default 'pending' check (status in ('pending', 'sent', 'failed', 'skipped')),
  attempts     int not null default 0,
  claimed_at   timestamptz,
  sent_at      timestamptz,
  last_error   text,
  created_at   timestamptz not null default now()
);
-- מניעת כפילות: משתמש אחד פעם אחת בכל שליחה (מיילי ניסיון — בנפרד)
create unique index hdm_broadcast_recipients_once on public.hdm_broadcast_recipients (broadcast_id, user_id) where not is_test;
create index hdm_broadcast_recipients_pending on public.hdm_broadcast_recipients (id) where status = 'pending';
create index hdm_broadcast_recipients_sent_at on public.hdm_broadcast_recipients (sent_at) where sent_at is not null;
create table public.hdm_broadcast_settings (
  id          int primary key default 1 check (id = 1),
  daily_limit int not null default 250 check (daily_limit between 1 and 100000),
  per_run     int not null default 25  check (per_run between 1 and 500)
);
insert into public.hdm_broadcast_settings default values;
alter table public.hdm_marketing_prefs      enable row level security;
alter table public.hdm_broadcasts           enable row level security;
alter table public.hdm_broadcast_recipients enable row level security;
alter table public.hdm_broadcast_settings   enable row level security;
revoke all on public.hdm_marketing_prefs, public.hdm_broadcasts, public.hdm_broadcast_recipients, public.hdm_broadcast_settings
  from public, anon, authenticated;

-- ---------------------------------------------------------------------
-- 2. מי זכאי לקבל דיוור (פנימי)
-- ---------------------------------------------------------------------
create function public.hdm_broadcast_eligible(p_audience text)
returns table (user_id uuid, email text, profile_id text, plan text)
language sql stable security definer set search_path = '' as $$
  select u.id, u.email::text, a.profile_id, public.hdm_plan_of(a.profile_id)
    from public.hdm_marketing_prefs m
    join auth.users u        on u.id = m.user_id
    join public.hdm_accounts a on a.auth_user_id = u.id
   where m.opted_in
     and u.email is not null and u.email like '%@%'
     and u.email_confirmed_at is not null
     and u.deleted_at is null
     and (u.banned_until is null or u.banned_until < now())
     and exists (select 1 from public.docs d where d.collection = 'profiles' and d.id = a.profile_id)
     and not public.hdm_is_age_blocked(a.profile_id)
     and not public.hdm_admin_is_test(u.id, u.email::text)
     and (coalesce(p_audience, 'all') = 'all' or public.hdm_plan_of(a.profile_id) = p_audience)
$$;
revoke all on function public.hdm_broadcast_eligible(text) from public, anon, authenticated;

create function public.hdm_broadcast_require_admin()
returns uuid language plpgsql stable security definer set search_path = '' as $$
begin
  if not public.hdm_am_i_admin() then
    raise exception 'HDM_NOT_ADMIN' using errcode = 'P0001', hint = 'רק מנהל מורשה יכול לנהל דיוור.';
  end if;
  return auth.uid();
end $$;
revoke all on function public.hdm_broadcast_require_admin() from public, anon, authenticated;

-- ---------------------------------------------------------------------
-- 3. משתמש: הסכמה לדיוור והסרה
-- ---------------------------------------------------------------------
create function public.hdm_marketing_get()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m public.hdm_marketing_prefs%rowtype;
begin
  if auth.uid() is null then raise exception 'HDM_NOT_SIGNED_IN' using errcode = 'P0001'; end if;
  select * into m from public.hdm_marketing_prefs where user_id = auth.uid();
  return jsonb_build_object('optedIn', coalesce(m.opted_in, false), 'optedInAt', m.opted_in_at, 'optedOutAt', m.opted_out_at);
end $$;

create function public.hdm_marketing_set(p_opt_in boolean, p_consent_text text default null)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare uid uuid := auth.uid();
begin
  if uid is null then raise exception 'HDM_NOT_SIGNED_IN' using errcode = 'P0001'; end if;
  if p_opt_in is null then raise exception 'HDM_INVALID' using errcode = 'P0001'; end if;
  insert into public.hdm_marketing_prefs as m (user_id, opted_in, opted_in_at, opted_out_at, source, consent_text, updated_at)
  values (uid, p_opt_in, case when p_opt_in then now() end, case when not p_opt_in then now() end, 'settings',
          case when p_opt_in then left(p_consent_text, 500) end, now())
  on conflict (user_id) do update set
    opted_in     = p_opt_in,
    opted_in_at  = case when p_opt_in and not m.opted_in then now() else m.opted_in_at end,
    opted_out_at = case when not p_opt_in and m.opted_in then now() else m.opted_out_at end,
    source       = 'settings',
    consent_text = case when p_opt_in then coalesce(left(p_consent_text, 500), m.consent_text) else m.consent_text end,
    updated_at   = now();
  -- הסרה: שום מייל שעוד לא נשלח לא יישלח
  if not p_opt_in then
    update public.hdm_broadcast_recipients set status = 'skipped', last_error = 'unsubscribed'
     where user_id = uid and status = 'pending' and not is_test;
  end if;
  return public.hdm_marketing_get();
end $$;

-- הסרה מהקישור במייל (גם בלי התחברות). מחזיר true אם האסימון תקין.
create function public.hdm_marketing_unsubscribe(p_token uuid, p_source text default 'unsubscribe_link')
returns boolean language plpgsql volatile security definer set search_path = '' as $$
declare uid uuid;
begin
  if p_token is null then return false; end if;
  update public.hdm_marketing_prefs
     set opted_in = false, opted_out_at = case when opted_in then now() else coalesce(opted_out_at, now()) end,
         source = case when p_source in ('unsubscribe_link', 'one_click') then p_source else 'unsubscribe_link' end, updated_at = now()
   where unsub_token = p_token
  returning user_id into uid;
  if uid is null then return false; end if;
  update public.hdm_broadcast_recipients set status = 'skipped', last_error = 'unsubscribed'
   where user_id = uid and status = 'pending' and not is_test;
  return true;
end $$;

-- ---------------------------------------------------------------------
-- 4. מנהל
-- ---------------------------------------------------------------------
create function public.hdm_admin_broadcast_count(p_audience text default 'all')
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare s public.hdm_broadcast_settings%rowtype; sent24 int;
begin
  perform public.hdm_broadcast_require_admin();
  if coalesce(p_audience, 'all') not in ('all', 'free', 'basic', 'plus', 'vip') then raise exception 'HDM_INVALID_AUDIENCE' using errcode = 'P0001'; end if;
  select * into s from public.hdm_broadcast_settings where id = 1;
  select count(*) into sent24 from public.hdm_broadcast_recipients where sent_at > now() - interval '24 hours';
  return jsonb_build_object(
    'audience', coalesce(p_audience, 'all'),
    'count', (select count(*) from public.hdm_broadcast_eligible(p_audience)),
    'byPlan', (select coalesce(jsonb_object_agg(plan, n), '{}'::jsonb) from (select plan, count(*) n from public.hdm_broadcast_eligible('all') group by plan) x),
    'optedInTotal', (select count(*) from public.hdm_marketing_prefs where opted_in),
    'dailyLimit', s.daily_limit, 'sentLast24h', sent24);
end $$;

create function public.hdm_admin_broadcast_save(p_id bigint, p_subject text, p_body text, p_audience text default 'all')
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare me uuid := public.hdm_broadcast_require_admin(); b public.hdm_broadcasts%rowtype;
begin
  if length(btrim(coalesce(p_subject, ''))) = 0 or length(btrim(coalesce(p_body, ''))) = 0 then
    raise exception 'HDM_EMPTY' using errcode = 'P0001', hint = 'חסרים כותרת או תוכן.';
  end if;
  if length(p_subject) > 150 or length(p_body) > 5000 then raise exception 'HDM_TOO_LONG' using errcode = 'P0001', hint = 'הכותרת או התוכן ארוכים מדי.'; end if;
  if coalesce(p_audience, 'all') not in ('all', 'free', 'basic', 'plus', 'vip') then raise exception 'HDM_INVALID_AUDIENCE' using errcode = 'P0001'; end if;
  if p_id is null then
    insert into public.hdm_broadcasts (subject, body_text, audience, created_by) values (btrim(p_subject), btrim(p_body), coalesce(p_audience, 'all'), me)
    returning * into b;
  else
    update public.hdm_broadcasts set subject = btrim(p_subject), body_text = btrim(p_body), audience = coalesce(p_audience, 'all'), updated_at = now()
     where id = p_id and status = 'draft' returning * into b;
    if b.id is null then raise exception 'HDM_NOT_DRAFT' using errcode = 'P0001', hint = 'אפשר לערוך רק טיוטה שעוד לא נשלחה.'; end if;
  end if;
  return jsonb_build_object('id', b.id, 'status', b.status);
end $$;

-- מייל ניסיון: רק לכתובת של המנהל המחובר (לא דורש הסכמה לדיוור — זו הכתובת שלו)
create function public.hdm_admin_broadcast_test(p_id bigint)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare me uuid := public.hdm_broadcast_require_admin(); b public.hdm_broadcasts%rowtype; em text;
begin
  select * into b from public.hdm_broadcasts where id = p_id for update;
  if b.id is null then raise exception 'HDM_NOT_FOUND' using errcode = 'P0001'; end if;
  select email::text into em from auth.users where id = me;
  if em is null then raise exception 'HDM_NO_EMAIL' using errcode = 'P0001'; end if;
  if b.last_test_at > now() - interval '30 seconds' then
    raise exception 'HDM_TOO_SOON' using errcode = 'P0001', hint = 'מייל ניסיון נשלח לפני רגע. נסו שוב בעוד חצי דקה.';
  end if;
  insert into public.hdm_marketing_prefs (user_id) values (me) on conflict (user_id) do nothing;   -- לאסימון ההסרה במייל הניסיון
  insert into public.hdm_broadcast_recipients (broadcast_id, user_id, is_test) values (b.id, me, true);
  update public.hdm_broadcasts set last_test_at = now() where id = b.id;
  return jsonb_build_object('queued', true, 'to', em);
end $$;

-- שליחה: רק מטיוטה, רק אם מספר הנמענים שהמנהל אישר זהה למספר כרגע. כל נמען פעם אחת.
create function public.hdm_admin_broadcast_send(p_id bigint, p_expected_count int)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare me uuid := public.hdm_broadcast_require_admin(); b public.hdm_broadcasts%rowtype; n int;
begin
  select * into b from public.hdm_broadcasts where id = p_id for update;
  if b.id is null then raise exception 'HDM_NOT_FOUND' using errcode = 'P0001'; end if;
  if b.status <> 'draft' then raise exception 'HDM_ALREADY_SENT' using errcode = 'P0001', hint = 'המייל הזה כבר נשלח או בוטל.'; end if;
  select count(*) into n from public.hdm_broadcast_eligible(b.audience);
  if n = 0 then raise exception 'HDM_NO_RECIPIENTS' using errcode = 'P0001', hint = 'אין נמענים שאישרו קבלת דיוור.'; end if;
  if p_expected_count is distinct from n then
    raise exception 'HDM_COUNT_CHANGED' using errcode = 'P0001', hint = 'מספר הנמענים השתנה (' || n || '). אשרו שוב.';
  end if;
  insert into public.hdm_broadcast_recipients (broadcast_id, user_id)
  select b.id, e.user_id from public.hdm_broadcast_eligible(b.audience) e
  on conflict do nothing;
  update public.hdm_broadcasts set status = 'sending', queued_at = now(), queued_by = me, updated_at = now(),
         recipients = (select count(*) from public.hdm_broadcast_recipients where broadcast_id = b.id and not is_test)
   where id = b.id;
  return jsonb_build_object('id', b.id, 'status', 'sending', 'recipients', n);
end $$;

create function public.hdm_admin_broadcast_cancel(p_id bigint)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare me uuid := public.hdm_broadcast_require_admin(); b public.hdm_broadcasts%rowtype; n int;
begin
  select * into b from public.hdm_broadcasts where id = p_id for update;
  if b.id is null then raise exception 'HDM_NOT_FOUND' using errcode = 'P0001'; end if;
  if b.status not in ('draft', 'sending') then raise exception 'HDM_NOT_CANCELABLE' using errcode = 'P0001', hint = 'השליחה כבר הסתיימה.'; end if;
  update public.hdm_broadcast_recipients set status = 'skipped', last_error = 'canceled' where broadcast_id = b.id and status = 'pending';
  get diagnostics n = row_count;
  update public.hdm_broadcasts set status = 'canceled', finished_at = now(), updated_at = now() where id = b.id;
  return jsonb_build_object('id', b.id, 'status', 'canceled', 'notSent', n);
end $$;

create function public.hdm_admin_broadcast_list(p_limit int default 50)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  perform public.hdm_broadcast_require_admin();
  return (select coalesce(jsonb_agg(x order by x.id desc), '[]'::jsonb) from (
    select b.id, b.subject, b.body_text as body, b.audience, b.status, b.created_at as "createdAt", b.queued_at as "queuedAt",
           b.finished_at as "finishedAt", b.recipients, b.last_test_at as "lastTestAt",
           (select count(*) from public.hdm_broadcast_recipients r where r.broadcast_id = b.id and not r.is_test and r.status = 'sent')    as sent,
           (select count(*) from public.hdm_broadcast_recipients r where r.broadcast_id = b.id and not r.is_test and r.status = 'failed')  as failed,
           (select count(*) from public.hdm_broadcast_recipients r where r.broadcast_id = b.id and not r.is_test and r.status = 'pending') as pending,
           (select count(*) from public.hdm_broadcast_recipients r where r.broadcast_id = b.id and not r.is_test and r.status = 'skipped') as skipped,
           (select r.status from public.hdm_broadcast_recipients r where r.broadcast_id = b.id and r.is_test order by r.id desc limit 1) as "lastTestStatus"
      from public.hdm_broadcasts b order by b.id desc limit least(greatest(coalesce(p_limit, 50), 1), 200)) x);
end $$;

-- ---------------------------------------------------------------------
-- 5. השולח (פונקציית hdm-broadcast-mailer, service_role בלבד)
-- ---------------------------------------------------------------------
-- תופס עד p_limit נמענים (ניסיונות קודם), בתוך המגבלה היומית. מי שהסיר את עצמו — מסומן skipped ולא נשלח.
create function public.hdm_broadcast_claim(p_limit int default 25)
returns table (id bigint, broadcast_id bigint, is_test boolean, to_email text, subject text, body_text text, unsub_token uuid)
language plpgsql volatile security definer set search_path = '' as $$
#variable_conflict use_column
declare s public.hdm_broadcast_settings%rowtype; room int;
begin
  select * into s from public.hdm_broadcast_settings where id = 1;
  -- הסרות שקרו בינתיים
  update public.hdm_broadcast_recipients r set status = 'skipped', last_error = 'unsubscribed'
   where r.status = 'pending' and not r.is_test
     and not exists (select 1 from public.hdm_marketing_prefs m where m.user_id = r.user_id and m.opted_in);
  update public.hdm_broadcast_recipients r set status = 'skipped', last_error = 'no_email'
   where r.status = 'pending' and not exists (select 1 from auth.users u where u.id = r.user_id and u.email like '%@%' and u.deleted_at is null);
  perform public.hdm_broadcast_finalize(b.id) from public.hdm_broadcasts b where b.status = 'sending';
  room := greatest(s.daily_limit - (select count(*) from public.hdm_broadcast_recipients x where x.sent_at > now() - interval '24 hours'), 0);
  return query
  with c as (
    update public.hdm_broadcast_recipients r set claimed_at = now(), attempts = r.attempts + 1
     where r.id in (select x.id from public.hdm_broadcast_recipients x
                     join public.hdm_broadcasts b on b.id = x.broadcast_id
                    where x.status = 'pending' and x.attempts < 3
                      and (x.claimed_at is null or x.claimed_at < now() - interval '10 minutes')
                      and (x.is_test or b.status = 'sending')
                    order by x.is_test desc, x.id
                    limit least(greatest(coalesce(p_limit, s.per_run), 1), s.per_run, room)
                    for update of x skip locked)
    returning r.id, r.broadcast_id, r.is_test, r.user_id)
  select c.id, c.broadcast_id, c.is_test, u.email::text,
         case when c.is_test then '[ניסיון] ' || b.subject else b.subject end, b.body_text, m.unsub_token
    from c join public.hdm_broadcasts b on b.id = c.broadcast_id
           join auth.users u on u.id = c.user_id
           join public.hdm_marketing_prefs m on m.user_id = c.user_id
   order by c.id;
end $$;

-- p_retry = true: תקלה זמנית (למשל מגבלת קצב של Brevo) — חוזר לתור בלי לנצל ניסיון
create function public.hdm_broadcast_done(p_id bigint, p_ok boolean, p_error text default null, p_retry boolean default false)
returns void language plpgsql volatile security definer set search_path = '' as $$
declare bid bigint;
begin
  update public.hdm_broadcast_recipients r set
    status     = case when p_ok then 'sent' when p_retry then 'pending' when r.attempts >= 3 then 'failed' else 'pending' end,
    sent_at    = case when p_ok then now() else r.sent_at end,
    attempts   = case when p_retry and not p_ok then greatest(r.attempts - 1, 0) else r.attempts end,
    claimed_at = case when p_ok then r.claimed_at else null end,
    last_error = case when p_ok then null else left(p_error, 300) end
   where r.id = p_id and r.status = 'pending'
  returning r.broadcast_id into bid;
  if bid is not null then perform public.hdm_broadcast_finalize(bid); end if;
end $$;

create function public.hdm_broadcast_finalize(p_bid bigint)
returns void language plpgsql volatile security definer set search_path = '' as $$
begin
  update public.hdm_broadcasts b set
    status = case when exists (select 1 from public.hdm_broadcast_recipients r where r.broadcast_id = b.id and not r.is_test and r.status = 'failed')
                  then 'partial' else 'sent' end,
    finished_at = now(), updated_at = now()
   where b.id = p_bid and b.status = 'sending'
     and not exists (select 1 from public.hdm_broadcast_recipients r where r.broadcast_id = b.id and not r.is_test and r.status = 'pending');
end $$;

-- ---------------------------------------------------------------------
-- 6. הרשאות
-- ---------------------------------------------------------------------
revoke all on function public.hdm_marketing_get(), public.hdm_marketing_set(boolean, text), public.hdm_marketing_unsubscribe(uuid, text),
  public.hdm_admin_broadcast_count(text), public.hdm_admin_broadcast_save(bigint, text, text, text), public.hdm_admin_broadcast_test(bigint),
  public.hdm_admin_broadcast_send(bigint, int), public.hdm_admin_broadcast_cancel(bigint), public.hdm_admin_broadcast_list(int),
  public.hdm_broadcast_claim(int), public.hdm_broadcast_done(bigint, boolean, text, boolean), public.hdm_broadcast_finalize(bigint)
  from public, anon, authenticated;
grant execute on function public.hdm_marketing_get(), public.hdm_marketing_set(boolean, text),
  public.hdm_admin_broadcast_count(text), public.hdm_admin_broadcast_save(bigint, text, text, text), public.hdm_admin_broadcast_test(bigint),
  public.hdm_admin_broadcast_send(bigint, int), public.hdm_admin_broadcast_cancel(bigint), public.hdm_admin_broadcast_list(int)
  to authenticated;
grant execute on function public.hdm_marketing_unsubscribe(uuid, text) to anon, authenticated, service_role;
grant execute on function public.hdm_broadcast_claim(int), public.hdm_broadcast_done(bigint, boolean, text, boolean), public.hdm_broadcast_finalize(bigint)
  to service_role;

-- ---------------------------------------------------------------------
-- 7. הטיוטה הראשונה — טיוטה בלבד, לא נשלחת
-- ---------------------------------------------------------------------
insert into public.hdm_broadcasts (subject, body_text, audience, status) values (
  '❤️ מתנה חדשה בחיים דרך מספרים – לייקים בחינם וללא הגבלה!',
  E'חדשות טובות! 🎉\n\nמעכשיו תוכלו לשלוח לייקים 🎯 ללא הגבלה ובחינם!\n\nראיתם מישהו או מישהי שמוצאים חן בעיניכם? לחצו 🎯 והראו עניין.\n\nאם גם הצד השני סימן אתכם – יש התאמה הדדית! ❤️\n\nרוצים להתחיל לדבר? הצטרפו לאחד ממסלולי המנויים שלנו ופתחו את הצ’אט.\n\nחיים דרך מספרים – אהבה היא לא מקרית!\n\nhttps://haimderechmisparim.com',
  'all', 'draft');

-- ---------------------------------------------------------------------
-- 8. משימה מתוזמנת (רק אם pg_cron + hdm_cron_secret קיימים; אחרת — הודעה בלבד)
-- ---------------------------------------------------------------------
do $$
declare ref text := case when to_regclass('public.hdm_staging_marker') is not null then 'ousepgdvzammgkxkweze' else 'qtspzigjlbtckqfyaubp' end; ok boolean := false;
begin
  if to_regclass('cron.job') is not null and to_regclass('vault.decrypted_secrets') is not null then
    execute 'select exists (select 1 from vault.decrypted_secrets where name = ''hdm_cron_secret'' and length(decrypted_secret) >= 32)' into ok;
  end if;
  if not ok then
    raise notice 'pg_cron / hdm_cron_secret לא קיימים — המשימה המתוזמנת לא נוצרה (אפשר לשלוח מלוח הניהול).';
    return;
  end if;
  execute 'select cron.unschedule(jobid) from cron.job where jobname = ''hdm-broadcast-mailer''';
  execute 'select cron.schedule($1, $2, $3)' using 'hdm-broadcast-mailer', '*/5 * * * *', format($job$
    select net.http_post(
      url := 'https://%s.supabase.co/functions/v1/hdm-broadcast-mailer',
      headers := jsonb_build_object('content-type', 'application/json',
                   'x-hdm-cron', (select decrypted_secret from vault.decrypted_secrets where name = 'hdm_cron_secret')),
      body := '{}'::jsonb, timeout_milliseconds := 60000);
  $job$, ref);
end $$;

-- ---------------------------------------------------------------------
-- 9. בדיקות אחרי (נכשל = הכול מתבטל)
-- ---------------------------------------------------------------------
do $$
declare b hdm_bc_pre%rowtype;
begin
  select * into b from hdm_bc_pre;
  if b.u <> (select count(*) from auth.users) or b.d <> (select count(*) from public.docs) then raise exception 'עצירה: משתמשים / נתונים השתנו.'; end if;
  if b.s is distinct from (select md5(coalesce(string_agg(to_jsonb(s)::text, ',' order by s.profile_id), '')) from public.hdm_subscriptions s) then raise exception 'עצירה: מנויים השתנו.'; end if;
  if b.p is distinct from (select md5(coalesce(string_agg(to_jsonb(p)::text, ',' order by p.plan), '')) from public.hdm_plans p) then raise exception 'עצירה: מסלולים השתנו.'; end if;
  if b.a <> (select count(*) from public.hdm_admins) then raise exception 'עצירה: מנהלים השתנו.'; end if;
  if (select count(*) from public.hdm_marketing_prefs where opted_in) <> 0 then raise exception 'עצירה: אף משתמש לא אמור להיות מאושר לדיוור.'; end if;
  if (select count(*) from public.hdm_broadcasts where status <> 'draft') <> 0 or (select count(*) from public.hdm_broadcast_recipients) <> 0 then
    raise exception 'עצירה: נוצרה שליחה (אמורה להיות טיוטה בלבד).';
  end if;
  if has_function_privilege('anon', 'public.hdm_admin_broadcast_send(bigint, int)', 'execute')
     or has_function_privilege('authenticated', 'public.hdm_broadcast_claim(int)', 'execute') then
    raise exception 'עצירה: הרשאות לא נכונות.';
  end if;
end $$;
do $$ begin
  if to_regclass('public.hdm_release_marker') is not null then
    insert into public.hdm_release_marker (version, note) values ('production_broadcast_v1', 'דיוור מרוכז מלוח הניהול (טיוטה ראשונה בלבד)');
  end if;
end $$;
commit;

select id, status, audience, subject from public.hdm_broadcasts order by id;
```

**צפוי בסוף:** שורה אחת — `1 | draft | all | ❤️ מתנה חדשה בחיים דרך מספרים – לייקים בחינם וללא הגבלה!`.
שגיאה שמתחילה ב-"עצירה:" = שום דבר לא שונה. לעצור ולהחזיר את ההודעה.

---

## שלב 4 — אימות (קריאה בלבד)

```sql
select
  (select count(*) from public.hdm_broadcasts) as broadcasts,
  (select string_agg(status, ',') from public.hdm_broadcasts) as statuses,
  (select count(*) from public.hdm_broadcast_recipients) as recipients,
  (select count(*) from public.hdm_marketing_prefs where opted_in) as opted_in,
  (select daily_limit from public.hdm_broadcast_settings) as daily_limit,
  (select count(*) from cron.job where jobname = 'hdm-broadcast-mailer' and active) as cron_job,
  has_function_privilege('anon', 'public.hdm_admin_broadcast_send(bigint,int)', 'execute')        as anon_can_send,
  has_function_privilege('authenticated', 'public.hdm_broadcast_claim(int)', 'execute')           as app_can_claim,
  has_function_privilege('anon', 'public.hdm_marketing_unsubscribe(uuid,text)', 'execute')        as unsubscribe_link_ok,
  (select count(*) from public.hdm_subscriptions where source='manual' and plan='plus' and current_period_end is null and status='active') as manual_plus,
  (select md5(coalesce(string_agg(to_jsonb(s)::text, ',' order by s.profile_id), '')) from public.hdm_subscriptions s) as subs_md5,
  (select count(*) from auth.users) as users;
```

**צפוי:** `broadcasts` = 1, `statuses` = `draft`, `recipients` = 0, `opted_in` = 0, `daily_limit` = 250, `cron_job` = 1,
`anon_can_send` = false, `app_can_claim` = false, `unsubscribe_link_ok` = true;
`manual_plus` ו-`subs_md5` **זהים לשלב 1** (`users` יכול לעלות אם מישהו נרשם — תקין).

אחרי שהכול תואם: לכתוב ל-Claude "המיילים הותקנו". Claude בודק מבחוץ (קריאה ציבורית בלבד). את PR #50 ו-#51 Claude ממזג **רק אחרי אישור מפורש של הבעלים**, ואז מוודא שהכפתור 📧 מופיע בלוח הניהול.

---

## אחרי הפרסום — לבעלים בלבד (מהאייפון)
1. הגדרות ← לוח ניהול למנהלים ← **📧 שליחת מייל למשתמשים**.
2. הטיוטה "❤️ מתנה חדשה…" נפתחת. **👁 תצוגה מקדימה** — לבדוק עיצוב.
3. **🧪 מייל ניסיון אליי** — נשלח רק לכתובת שלך (עד כמה דקות).
4. רק באישורך: **📤 שליחה…** → מוצג מספר הנמענים → להקליד את המספר → **✅ אישור ושליחה**.
   מקבלים רק מי שאישר דיוור בהגדרות. בכל מייל: כפתור "כניסה לאפליקציה" וקישור הסרה.

---

## ביטול (רק אם יש תקלה)

**א. עצירה מיידית של שליחה שכבר התחילה** (בלי למחוק כלום):
```sql
update public.hdm_broadcast_recipients set status = 'skipped', last_error = 'canceled' where status = 'pending';
update public.hdm_broadcasts set status = 'canceled', finished_at = now() where status = 'sending';
select cron.unschedule('hdm-broadcast-mailer');
```

**ב. הסרה מלאה של המערכת** (מוחק רק את הטבלאות והפונקציות החדשות של הדיוור — כולל הסכמות והיסטוריה; לא נוגע בשום דבר אחר):
```sql
begin;
do $$ begin
  if to_regclass('public.hdm_release_marker') is null or to_regclass('public.hdm_staging_marker') is not null then
    raise exception 'עצירה: זה לא Production. שום דבר לא שונה.';
  end if;
end $$;
do $$ begin
  if to_regclass('cron.job') is not null then perform cron.unschedule(jobid) from cron.job where jobname = 'hdm-broadcast-mailer'; end if;
end $$;
drop function if exists public.hdm_marketing_get(), public.hdm_marketing_set(boolean, text), public.hdm_marketing_unsubscribe(uuid, text),
  public.hdm_admin_broadcast_count(text), public.hdm_admin_broadcast_save(bigint, text, text, text), public.hdm_admin_broadcast_test(bigint),
  public.hdm_admin_broadcast_send(bigint, int), public.hdm_admin_broadcast_cancel(bigint), public.hdm_admin_broadcast_list(int),
  public.hdm_broadcast_claim(int), public.hdm_broadcast_done(bigint, boolean, text, boolean), public.hdm_broadcast_finalize(bigint),
  public.hdm_broadcast_eligible(text), public.hdm_broadcast_require_admin();
drop table if exists public.hdm_broadcast_recipients, public.hdm_broadcasts, public.hdm_broadcast_settings, public.hdm_marketing_prefs;
delete from public.hdm_release_marker where version = 'production_broadcast_v1';
commit;
```
ואחר כך: למחוק את הפונקציה `hdm-broadcast-mailer` (או להשאיר — בלי הטבלאות היא לא עושה כלום ומחזירה שגיאה).
Claude מחזיר את האפליקציה לגרסה הקודמת אם צריך. בלי המערכת, כפתור 📧 מציג שגיאה למנהל בלבד, ותיבת ההסכמה בהגדרות מוסתרת.

---

## מה נבדק לפני כן
- 53/53 בדיקות SQL (הרשאות מנהל, ספירת נמענים לפי מסלול, מייל ניסיון, אישור לפי מספר, מניעת כפילות, הסרה מהקישור ומההגדרות, מגבלה יומית, 429 מ-Brevo, היסטוריה, ביטול) + 12/12 בדיקות הרצה על מסד מקומי שנבנה מקובצי ה-Production.
- 8/8 בדיקות יחידה לשולח; התצוגה המקדימה בלוח הניהול זהה למייל שנשלח; 14/14 בדיקות ממשק ברוחב אייפון.
