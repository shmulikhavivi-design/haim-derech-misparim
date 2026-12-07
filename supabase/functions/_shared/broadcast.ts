// =====================================================================
// חיים דרך מספרים — דיוור מרוכז: עיצוב המייל ושליחה מהתור (hdm_broadcast_recipients) דרך ה-API של Brevo.
// לב הלוגיקה, בלי Deno.serve — כדי שאפשר לבדוק אותו עם fetch ו-rpc מדומים.
// - בלי BREVO_API_KEY או MAIL_FROM: לא נוגעים בתור. DRY_RUN=1: לא שולחים ולא מסמנים.
// - מניעת כפילות: כל נמען נתפס בשרת (hdm_broadcast_claim) לפני השליחה, ומסומן אחרי (hdm_broadcast_done).
// - מגבלת קצב של Brevo (429) / תקלת שרת (5xx) / רשת: הנמען חוזר לתור בלי לנצל ניסיון, והריצה נעצרת.
// - בכל מייל: כפתור כניסה לאפליקציה, קישור הסרה אישי, וכותרות List-Unsubscribe (הסרה בלחיצה אחת).
// =====================================================================
export const BREVO_URL = 'https://api.brevo.com/v3/smtp/email';
export const APP_URL = 'https://haimderechmisparim.com';
export type Rpc = (fn: string, args: Record<string, unknown>) => Promise<{ data: unknown; error: { message: string } | null }>;
export type BroadcastMail = {
  id: number; broadcast_id: number; is_test: boolean; to_email: string; subject: string; body_text: string; unsub_token: string;
};

const esc = (s: string) => String(s ?? '').replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c] as string);

export function unsubscribeUrl(token: string): string {
  return APP_URL + '/?unsubscribe=' + encodeURIComponent(token);
}

// אותו עיצוב בדיוק משמש גם לתצוגה המקדימה בלוח הניהול (hdmBcHtml ב-staging.html — נבדק שהם זהים)
export function broadcastHtml(subject: string, text: string, unsubUrl: string): string {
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

export function broadcastText(text: string, unsubUrl: string): string {
  return String(text ?? '').trim() + '\n\n—\nכניסה לאפליקציה: ' + APP_URL + '\nלהסרה מרשימת הדיוור: ' + unsubUrl + '\n';
}

export function brevoBroadcastBody(m: BroadcastMail, from: string, replyTo: string, oneClickUrl: string) {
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

export async function sendBroadcastQueue(env: (k: string) => string, rpc: Rpc, fetchFn: typeof fetch, limit = 25) {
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
