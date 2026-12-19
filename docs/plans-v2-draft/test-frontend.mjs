import fs from 'node:fs';
import assert from 'node:assert/strict';
import vm from 'node:vm';
const file=process.argv[2]||'review-candidate.html';
const s=fs.readFileSync(file,'utf8');
const slice=(start,end)=>{let a=s.indexOf(start),b=s.indexOf(end,a);assert(a>=0&&b>a,'missing reviewed code '+start);return s.slice(a,b)};
const ctx=vm.createContext({});
vm.runInContext(slice('  var HDM_PLAN_INFO =','  // הזמנת שירותים מלימור (VIP).')+
slice('  function hdmPlanKnown(){','  function hdmIsActive(')+
slice('  function hdmCanOpenNewChat(){','  // התאמה הדדית במסלול חינם:')+
'\nvar myId="synthetic"; var hdmEnt=null;',ctx);
const run=(source)=>vm.runInContext(source,ctx);
for(const plan of ['free','basic','plus','vip']){
 run('hdmEnt='+JSON.stringify({forId:'synthetic',installed:true,plan,canChat:true,chatsLimit:null,seeWhoTargeted:plan!=='free'}));
 assert.equal(run('hdmFeatures().chat'),true);
 assert.equal(run('hdmCanOpenNewChat()'),true);
 assert.equal(run('hdmFeatures().whoLiked'),plan!=='free');
}
run('hdmEnt={forId:"synthetic",installed:true,plan:"free",canChat:false,chatsLimit:0}');
assert.equal(run('hdmCanOpenNewChat()'),false,'old server must remain authoritative');
assert.match(run('hdmPlanErrText({message:"HDM_LIKE_LIMIT"})'),/5/);
assert.match(run('HDM_PLAN_INFO.free.items.join(" ")'),/5/);
assert.equal(run('HDM_PLAN_INFO.basic.price'),'₪29.90');
assert.equal(run('HDM_PLAN_INFO.plus.price'),'₪48.90');
assert.equal(run('HDM_PLAN_INFO.vip.price'),'₪79.90');
console.log('PASS candidate runtime plan helpers, server-authoritative chat, quota message, prices and premium access flags. No browser or live DB.');
