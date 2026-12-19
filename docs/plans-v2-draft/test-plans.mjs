import {PGlite} from '@electric-sql/pglite';
import assert from 'node:assert/strict';
import fs from 'node:fs';
const db=new PGlite(); let passed=0;
const q=async(sql,params=[])=> (await db.query(sql,params)).rows;
const exec=async sql=>db.exec(sql);
const check=async(name,fn)=>{await fn();passed++;console.log('PASS',name)};
const become=async(id)=>{await exec('reset role');await q("select set_config('hdm.test_profile',$1,false)",[id]);await exec('set role authenticated')};
const admin=()=>exec('reset role');
const rpc=async(target)=>(await q('select public.hdm_send_target($1) as v',[target]))[0].v;
const open=async(target)=>(await q('select public.hdm_open_chat($1) as v',[target]))[0].v;
const expect=async(fn,re)=>assert.rejects(fn,e=>re.test(e.message));
const getCount=async(id)=>{await admin();return Number((await q("select coalesce((select used from hdm_plan_v2_private.daily_likes where profile_id=$1 and local_day=(now() at time zone 'Asia/Jerusalem')::date),0) n",[id]))[0].n)};
try{
 await exec(fs.readFileSync('fixture.sql','utf8'));
 await exec(fs.readFileSync('server-candidate.sql','utf8'));
 const ids=['alice','bob','charlie','basic','plus','vip','expired','blocked','minor','hidden','old1','old2','fresh',...Array.from({length:25},(_,i)=>'p'+i)];
 for(const id of ids)await q("insert into docs(collection,id,data) values('profiles',$1,'{}')",[id]);
 for(const p of ['basic','plus','vip'])await q("insert into hdm_subscriptions values($1,$1,'active',now()+interval '1 day')",[p]);
 await exec("insert into hdm_subscriptions values('expired','plus','active',now()-interval '1 day'); insert into hdm_profile_private values('minor',true); insert into hdm_hidden_profiles values('hidden'); insert into docs(collection,id,data) values('blocks','alice__blocked','{}')");
 await check('plan rows: prices and paid features unchanged; Free and Basic unrestricted mutual chats',async()=>{
 const a=await q("select plan, price_agorot, can_chat, monthly_new_chats, rating_details, see_who_targeted, limor_discount_pct from hdm_plans order by sort_order");
 assert.deepEqual(a.map(x=>x.price_agorot),[0,2990,4890,7990]); assert(a.every(x=>x.can_chat&&x.monthly_new_chats===null));
 assert.equal(a[0].see_who_targeted,false);assert.equal(a[1].see_who_targeted,true);assert.equal(a[2].see_who_targeted,true);assert.equal(a[2].rating_details,true);assert.equal(a[3].limor_discount_pct,30);
 });
 await check('one-sided Free target cannot open chat; opposing target opens exactly once',async()=>{
 await become('alice'); assert.equal((await rpc('bob')).mutual,false);await expect(()=>open('bob'),/HDM_NOT_MUTUAL/);
 await become('bob');assert.equal((await rpc('alice')).chat,'opened');assert.equal((await rpc('alice')).chat,'exists');
 await admin();assert.equal((await q("select count(*)::int n from docs where collection='chats' and id='alice__bob'"))[0].n,1);
 });
 await check('Free message send/read, sender identity, history immutable, third party cannot read',async()=>{
 await become('alice'); await q("update docs set data=jsonb_set(data,'{messages}',$1::jsonb) where collection='chats' and id='alice__bob'",[JSON.stringify([{senderId:'alice',text:'hello'}])]);
 await become('bob');assert.equal((await q("select data->'messages' m from docs where collection='chats' and id='alice__bob'"))[0].m[0].text,'hello');
 await expect(()=>q("update docs set data=jsonb_set(data,'{messages}',$1::jsonb) where collection='chats' and id='alice__bob'",[JSON.stringify([{senderId:'alice',text:'hello'},{senderId:'alice',text:'spoof'}])]),/HDM_SENDER_MISMATCH/);
 await expect(()=>q("update docs set data=jsonb_set(data,'{messages}','[]'::jsonb) where collection='chats' and id='alice__bob'"),/HDM_CHAT_HISTORY_LOCKED/);
 await become('charlie'); assert.equal((await q("select * from docs where collection='chats' and id='alice__bob'")).length,0);
 });
 await check('free rejects blocked, minor, hidden, self and non-existent targets without consuming quota',async()=>{
 await become('alice');for(const id of ['blocked','minor','hidden','alice','unknown'])await expect(()=>rpc(id),/HDM_(NOT_AVAILABLE|TARGET_UNAVAILABLE)/);
 assert.equal(await getCount('alice'),1);
 });
 await check('5 new daily targets; 6th denied; retries do not consume a second slot',async()=>{
 await become('alice');for(let i=0;i<4;i++)assert.equal((await rpc('p'+i)).targeted,true);
 await expect(()=>rpc('p4'),/HDM_LIKE_LIMIT/);assert.equal((await rpc('p0')).targeted,true); assert.equal(await getCount('alice'),5);
 await become('alice');assert.equal((await q("select hdm_remove_target('p0') x"))[0].x,true);await expect(()=>rpc('p0'),/HDM_LIKE_LIMIT/);
 });
 await check('midnight Israel date: old day usage does not block today; summer/winter local day conversion',async()=>{
 await admin();await exec("insert into hdm_plan_v2_private.daily_likes values('fresh',(now() at time zone 'Asia/Jerusalem')::date-1,5)");
 await become('fresh');assert.equal((await rpc('p0')).targeted,true);assert.equal(await getCount('fresh'),1);
 const row=(await q("select ('2026-12-19 22:01+00'::timestamptz at time zone 'Asia/Jerusalem')::date::text winter,('2026-06-19 21:01+00'::timestamptz at time zone 'Asia/Jerusalem')::date::text summer"))[0];assert.deepEqual(row,{winter:'2026-12-20',summer:'2026-06-20'});
 });
 await check('Basic, Plus, VIP exceed 5 daily targets; expired Plus gets Free quota',async()=>{
 for(const p of ['basic','plus','vip']){await become(p);for(let i=0;i<21;i++)assert.equal((await rpc('p'+i)).targeted,true);assert.equal(await getCount(p),0)}
 await become('expired');for(let i=0;i<5;i++)await rpc('p'+i);await expect(()=>rpc('p5'),/HDM_LIKE_LIMIT/);
 });
 await check('incoming likes visible to Basic, Plus and VIP only',async()=>{
 await become('charlie');await rpc('basic');await rpc('plus');await rpc('vip');await rpc('bob');
 await expect(()=>q('select hdm_who_targeted_me()'),/HDM_PLAN_REQUIRED/);
 for(const p of ['basic','plus','vip']){await become(p);const r=(await q('select hdm_who_targeted_me() v'))[0].v;assert(r.some(x=>x.id==='charlie'))}
 await become('bob');await expect(()=>q('select hdm_who_targeted_me()'),/HDM_PLAN_REQUIRED/);
 });
 await check('Basic can open more than previous 5 mutual chats; Free can open old mutual',async()=>{
 for(let i=0;i<7;i++){await become('p'+i);assert.equal((await rpc('basic')).chat,'opened')}
 await admin();await exec("insert into docs(collection,id,data) values('interests','old1__old2','{}'),('interests','old2__old1','{}')");
 await become('old1');assert.equal(await open('old2'),'opened');
 });
 await check('authenticated cannot write or read quota ledger, directly insert interest, or call internal open RPC',async()=>{
 await become('alice');await expect(()=>q('select * from hdm_plan_v2_private.daily_likes'),/permission denied/);
 await expect(()=>q("insert into hdm_plan_v2_private.daily_likes values('alice',current_date,1)"),/permission denied/);
 await expect(()=>q("insert into docs(collection,id,data) values('interests','alice__p24','{}')"),/row-level security/);
 await expect(()=>q("select hdm_open_chat_internal('alice','bob')"),/permission denied/);
 await expect(()=>q("insert into docs(collection,id,data) values('chats','alice__p24','{}')"),/HDM_CHAT_NOT_OPEN/);
 });
 await check('anon cannot call authenticated target/chat RPCs',async()=>{
 await admin();await exec('set role anon');await expect(()=>q("select hdm_send_target('p0')"),/permission denied/);await expect(()=>q("select hdm_open_chat('p0')"),/permission denied/);
 });
 await check('blocked pair cannot send new messages even if pre-existing chat',async()=>{
 await admin();await exec("insert into docs(collection,id,data) values('blocks','bob__alice','{}')");
 await become('alice');await expect(()=>q("update docs set data=jsonb_set(data,'{messages}',$1::jsonb) where collection='chats' and id='alice__bob'",[JSON.stringify([{senderId:'alice',text:'hello'},{senderId:'alice',text:'new'}])]),/HDM_NOT_AVAILABLE/);
 });
 await check('legacy mutual does not open a new chat with hidden or underage profile',async()=>{
 await admin();await exec("delete from hdm_hidden_profiles where profile_id='hidden'; insert into docs(collection,id,data) values('interests','charlie__minor','{}'),('interests','minor__charlie','{}'),('interests','charlie__hidden','{}'),('interests','hidden__charlie','{}'); insert into hdm_hidden_profiles values('hidden')");
 await become('charlie');await expect(()=>open('minor'),/HDM_NOT_AVAILABLE/);await expect(()=>open('hidden'),/HDM_NOT_AVAILABLE/);
 });
 await check('old daily quota pruned, deleting profile cascades quota without touching other profiles',async()=>{
 await admin();assert.equal((await q("select count(*)::int n from hdm_plan_v2_private.daily_likes where profile_id='fresh'"))[0].n,1);
 await exec("delete from docs where collection='profiles' and id='fresh'");
 assert.equal((await q("select count(*)::int n from hdm_plan_v2_private.daily_likes where profile_id='fresh'"))[0].n,0);
 assert.equal((await q("select count(*)::int n from hdm_plan_v2_private.daily_likes where profile_id='alice'"))[0].n,1);
 });
 await check('rollback restores prior plan flags and prices without deleting chats',async()=>{
 await admin();await exec(fs.readFileSync('rollback-candidate.sql','utf8'));
 const a=await q("select plan,price_agorot,can_chat,monthly_new_chats,see_who_targeted from hdm_plans order by sort_order");
 assert.deepEqual(a.map(x=>x.price_agorot),[0,2990,4890,7990]);assert.equal(a[0].can_chat,false);assert.equal(a[1].monthly_new_chats,5);assert.equal(a[1].see_who_targeted,false);
 assert.equal((await q("select count(*)::int n from docs where collection='chats' and id='alice__bob'"))[0].n,1);
 });
 console.log('RESULT',passed,'test groups passed on real local PostgreSQL/WASM; no live DB access.');
} finally {await db.close()}
