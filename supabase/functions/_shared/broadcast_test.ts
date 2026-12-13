import { assertEquals } from 'jsr:@std/assert@1';
import { APP_URL, BREVO_URL, broadcastHtml, brevoBroadcastBody, sendBroadcastQueue, unsubscribeUrl, type BroadcastMail, type Rpc } from './broadcast.ts';

const TOKEN = '3f2b9c8a-1d2e-4f50-8a9b-0c1d2e3f4a5b';
const mail = (id: number, test = false, kind: 'service' | 'marketing' = 'marketing'): BroadcastMail => ({ id, broadcast_id: 9, is_test: test, kind, to_email: `u${id}@example.invalid`,
  subject: '❤️ מתנה חדשה', body_text: 'שורה 1\n\nבקרו: https://haimderechmisparim.com', unsub_token: kind === 'marketing' ? TOKEN : null });
function setup(envs: Record<string, string>, queue: BroadcastMail[], statuses: number[] | 'throw', blocked?: number[]) {
  const calls: { fn: string; a: Record<string, unknown> }[] = []; const sent: { url: string; init: RequestInit }[] = [];
  const rpc: Rpc = async (fn, a) => { calls.push({ fn, a });
    if (fn === 'hdm_broadcast_begin') return { data: !(blocked ?? []).includes(a.p_id as number), error: null };
    return { data: fn === 'hdm_broadcast_claim_v3' ? queue : null, error: null }; };
  let i = 0;
  const f = (async (url: string, init: RequestInit) => { sent.push({ url, init }); if (statuses === 'throw') throw new Error('down'); return new Response('{}', { status: statuses[i++] }); }) as unknown as typeof fetch;
  return { env: (k: string) => envs[k] ?? '', rpc, f, calls, sent };
}
const OK = { BREVO_API_KEY: 'xkeysib-test', MAIL_FROM: 'noreply@example.invalid', MAIL_REPLY_TO: 'reply@example.invalid', SUPABASE_URL: 'https://x.supabase.co' };
const done = (s: ReturnType<typeof setup>) => s.calls.filter((c) => c.fn === 'hdm_broadcast_done').map((c) => c.a);

Deno.test('בלי מפתח Brevo / שולח — לא נוגעים בתור', async () => {
  for (const e of [{ MAIL_FROM: 'a@b.c' }, { BREVO_API_KEY: 'k' }]) {
    const s = setup(e, [mail(1)], [201]);
    assertEquals(await sendBroadcastQueue(s.env, s.rpc, s.f), { skipped: 'not_configured' }); assertEquals(s.calls.length, 0);
  }
});
Deno.test('DRY_RUN — לא שולחים ולא מסמנים', async () => {
  const s = setup({ ...OK, DRY_RUN: '1' }, [mail(1)], [201]);
  assertEquals(await sendBroadcastQueue(s.env, s.rpc, s.f), { skipped: 'dry_run' }); assertEquals(s.sent.length, 0); assertEquals(s.calls.length, 0);
});
Deno.test('שליחה מוצלחת — מסומן נשלח, עם הסרה בלחיצה אחת', async () => {
  const s = setup(OK, [mail(7)], [201]);
  assertEquals(await sendBroadcastQueue(s.env, s.rpc, s.f), { claimed: 1, sent: 1, failed: 0, deferred: 0, skipped: 0 });
  assertEquals(s.sent[0].url, BREVO_URL);
  const b = JSON.parse(String(s.sent[0].init.body));
  assertEquals(b.to, [{ email: 'u7@example.invalid' }]);
  assertEquals(b.headers['List-Unsubscribe-Post'], 'List-Unsubscribe=One-Click');
  assertEquals(b.headers['List-Unsubscribe'].startsWith('<https://x.supabase.co/functions/v1/hdm-broadcast-mailer?unsubscribe=' + TOKEN + '>'), true);
  assertEquals(b.htmlContent.includes(unsubscribeUrl(TOKEN)), true);
  assertEquals(b.htmlContent.includes('href="' + APP_URL + '"'), true);
  assertEquals(b.textContent.includes(unsubscribeUrl(TOKEN)), true);
  assertEquals(done(s), [{ p_id: 7, p_ok: true, p_error: null, p_retry: false }]);
});
Deno.test('שגיאה קבועה (400) — נכשל, ממשיכים לנמען הבא', async () => {
  const s = setup(OK, [mail(1), mail(2)], [400, 201]);
  assertEquals(await sendBroadcastQueue(s.env, s.rpc, s.f), { claimed: 2, sent: 1, failed: 1, deferred: 0, skipped: 0 });
  assertEquals(done(s)[0], { p_id: 1, p_ok: false, p_error: 'brevo 400', p_retry: false });
});
Deno.test('מגבלת קצב (429) — חוזר לתור; שאר הנמענים לא מתחילים ולא נשלחים בריצה הזו', async () => {
  const s = setup(OK, [mail(1), mail(2), mail(3)], [429, 201, 201]);
  assertEquals(await sendBroadcastQueue(s.env, s.rpc, s.f), { claimed: 3, sent: 0, failed: 0, deferred: 3, skipped: 0 });
  assertEquals(s.sent.length, 1);
  assertEquals(done(s), [{ p_id: 1, p_ok: false, p_error: 'brevo 429', p_retry: true }]);
  assertEquals(s.calls.filter((c) => c.fn === 'hdm_broadcast_begin').length, 1);
  assertEquals(s.calls.filter((c) => c.fn === 'hdm_broadcast_release').map((c) => c.a.p_id), [2, 3]);
});
Deno.test('תקלת תקשורת — לא ידוע אם נשלח: סופי, בלי שליחה חוזרת, והריצה נעצרת', async () => {
  const s = setup(OK, [mail(1), mail(2)], 'throw');
  const r = await sendBroadcastQueue(s.env, s.rpc, s.f);
  assertEquals([r.sent, r.failed, r.deferred], [0, 1, 1]);
  assertEquals(done(s)[0].p_retry, false);
  assertEquals(s.sent.length, 1);
  assertEquals(s.calls.filter((c) => c.fn === 'hdm_broadcast_release').map((c) => c.a.p_id), [2]);
});
Deno.test('Brevo 5xx — לא ידוע אם נשלח: סופי, בלי שליחה חוזרת', async () => {
  const s = setup(OK, [mail(1)], [503]);
  const r = await sendBroadcastQueue(s.env, s.rpc, s.f);
  assertEquals([r.sent, r.failed], [0, 1]);
  assertEquals(done(s)[0].p_retry, false);
});
Deno.test('בוטל / הוסר לפני השליחה (begin=false) — לא נשלח בכלל', async () => {
  const s = setup(OK, [mail(1), mail(2)], [201], [1]);
  assertEquals(await sendBroadcastQueue(s.env, s.rpc, s.f), { claimed: 2, sent: 1, failed: 0, deferred: 0, skipped: 1 });
  assertEquals(s.sent.length, 1);
  assertEquals(JSON.parse(String(s.sent[0].init.body)).to, [{ email: 'u2@example.invalid' }]);
  assertEquals(done(s).map((a) => a.p_id), [2]);
});
Deno.test('עיצוב: עברית מימין לשמאל, תוכן מוגן, קישורים פעילים', () => {
  const h = broadcastHtml('כותרת', 'שלום <b>x</b>\n\nhttps://haimderechmisparim.com', 'https://haimderechmisparim.com/?unsubscribe=t');
  assertEquals(h.includes('dir="rtl"'), true);
  assertEquals(h.includes('&lt;b&gt;x&lt;/b&gt;'), true);
  assertEquals(h.includes('<a href="https://haimderechmisparim.com" style="color:#F2D59A'), true);
  assertEquals(h.includes('כניסה לאפליקציה'), true);
  assertEquals(h.includes('להסרה מרשימת הדיוור'), true);
});
Deno.test('מייל ניסיון — מסומן בתגית נפרדת', () => {
  const b = brevoBroadcastBody(mail(1, true), 'a@b.c', '', 'https://x/functions/v1/hdm-broadcast-mailer');
  assertEquals(b.tags, ['hdm-broadcast-test', 'hdm-broadcast-9']);
  assertEquals((b.headers as Record<string, string>)['List-Unsubscribe'].includes('mailto:a@b.c'), true);
});
Deno.test('הודעת שירות — בלי קישור הסרה ובלי List-Unsubscribe, עם שורת "הודעת שירות"', async () => {
  const s = setup(OK, [mail(4, false, 'service')], [201]);
  assertEquals((await sendBroadcastQueue(s.env, s.rpc, s.f)).sent, 1);
  const b = JSON.parse(String(s.sent[0].init.body));
  assertEquals(b.headers['List-Unsubscribe'], undefined);
  assertEquals(b.htmlContent.includes('להסרה מרשימת הדיוור'), false);
  assertEquals(b.htmlContent.includes('הודעת שירות זו נשלחה אליך'), true);
  assertEquals(b.htmlContent.includes('כניסה לאפליקציה'), true);
  assertEquals(b.textContent.includes('unsubscribe'), false);
  assertEquals(b.tags[0], 'hdm-service');
});
Deno.test('הודעה שיווקית בלי אסימון הסרה — לא נשלחת בכלל', async () => {
  const m = { ...mail(5), unsub_token: null };
  const s = setup(OK, [m], [201]);
  const r = await sendBroadcastQueue(s.env, s.rpc, s.f);
  assertEquals([r.sent, r.skipped, s.sent.length], [0, 1, 0]);
  assertEquals(s.calls.filter((c) => c.fn === 'hdm_broadcast_begin').length, 0);
});
