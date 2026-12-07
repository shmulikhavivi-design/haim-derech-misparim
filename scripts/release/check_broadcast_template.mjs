// בודק שהתצוגה המקדימה בלוח הניהול (staging.html → hdmBcHtml) זהה בדיוק למייל שנשלח (broadcast.ts → broadcastHtml).
// הרצה: node --experimental-strip-types scripts/release/check_broadcast_template.mjs
import fs from 'node:fs'; import vm from 'node:vm'; import path from 'node:path'; import url from 'node:url';
const ROOT = path.resolve(path.dirname(url.fileURLToPath(import.meta.url)), '../..');
const html = fs.readFileSync(path.join(ROOT, 'staging.html'), 'utf8');
const m = html.match(/    function hdmBcHtml\(subject, text, unsubUrl, kind\)\{[\s\S]*?\n    \}\n/);
if (!m) { console.log('FAIL hdmBcHtml not found'); process.exit(1); }
const esc = html.match(/    function esc\(x\)\{.*\}\n/)[0];
const ctx = { }; vm.createContext(ctx);
vm.runInContext("var APP = 'https://haimderechmisparim.com';\n" + esc + m[0] + 'this.f = hdmBcHtml;', ctx);
const ts = await import(path.join(ROOT, 'supabase/functions/_shared/broadcast.ts'));
const cases = [['❤️ מתנה', 'חדשות טובות! 🎉\n\nשורה <b>x</b> & "y"\nשורה 2\n\nhttps://haimderechmisparim.com', 'https://haimderechmisparim.com/?unsubscribe=abc'],
  ['', '', ''], ['a', 'קישור: https://x.com/a?b=1&c=2.', 'u'],
  ['שירות', 'עדכון\n\nhttps://haimderechmisparim.com', '', 'service'], ['שיווקי', 'מבצע', 'https://x/?unsubscribe=t', 'marketing']];
let bad = 0; for (const c of cases) { const a = ctx.f(...c), b = ts.broadcastHtml(...c); if (a !== b) { bad++; console.log('FAIL', JSON.stringify(c[1]).slice(0, 40)); } }
console.log(bad ? 'FAIL template differs' : `PASS preview == email (${cases.length} cases)`); process.exit(bad ? 1 : 0);
