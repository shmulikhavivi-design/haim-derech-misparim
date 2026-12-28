import fs from 'node:fs';
import assert from 'node:assert/strict';
const [file]=process.argv.slice(2);
if(!file)throw Error('Usage: node check-candidate.mjs review-candidate.html');
const html=fs.readFileSync(file,'utf8');
let checked=0;
for(const m of html.matchAll(/<script\b([^>]*)>([\s\S]*?)<\/script>/gi)){
 if(/src=|application\/ld\+json|type=["']module/.test(m[1])||!m[2].trim())continue;
 new Function(m[2]);checked++;
}
assert(checked>=24);
assert(html.includes('HDM_LIKE_LIMIT'));
assert(html.includes('free:  { target: true,  chat: true,  chatLimit: null,'));
assert(html.includes('basic: { target: true,  chat: true,  chatLimit: null,'));
assert(html.includes('plans: { basic: 2990, plus: 4890, vip: 7990 }'));
assert(html.includes('var HDM_PLAN_SOON = { vip: true }'));
assert(html.includes('await window.__hdmRpc(\'hdm_open_chat\', {p_target: partnerId})'));
console.log(checked+' inline scripts parsed; static assertions passed. Not a database or runtime integration test.');
