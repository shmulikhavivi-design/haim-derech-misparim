const {test}=require('node:test');const assert=require('node:assert/strict');const fs=require('node:fs');const vm=require('node:vm');
const html=fs.readFileSync(process.env.HDM_STAGE_HTML||__dirname+'/../../staging.html','utf8');
const mod=html.slice(html.lastIndexOf('<script>\n')+9,html.lastIndexOf('</script>'));
function mock(plan='free',enabled=true,consent=true,profile='u'){
 const elements={}; const el=id=>elements[id]||(elements[id]={hidden:true,checked:false,disabled:false,textContent:''});
 let open=false;const ctx={myId:'u',window:null,document:{hidden:false,getElementById:el,addEventListener(){}},hdmLayerOpen:()=>open,hdmOpenLayer:()=>{open=true},hdmCloseLayer:()=>{open=false},hdmAdminCheck:async()=>true,hdmOpenAdmin:async()=>{},logoutToAuthChoice(){},setInterval(){},__sb:{rpc:async(n)=>({data:n==='hdm_my_entitlements'?{plan,profileId:profile}:{enabled,consent}})}};ctx.window=ctx;
 vm.runInNewContext(mod,ctx);return {ctx,el};
}
const settle=()=>new Promise(r=>setImmediate(r));
for(const [plan,enabled,consent,profile,visible] of [['free',true,true,'u',true],['basic',true,true,'u',false],['plus',true,true,'u',false],['vip',true,true,'u',false],['unknown',true,true,'u',false],['free',false,true,'u',false],['free',true,false,'u',false],['free',true,true,'other',false]]) test(JSON.stringify([plan,enabled,consent,profile]),async()=>{const {ctx,el}=mock(plan,enabled,consent,profile);ctx.hdmAdsEditorialOpen();await settle();assert.equal(!el('ads-preview-slot').hidden,visible);ctx.hdmAdsEditorialClose();assert.equal(el('ads-preview-slot').hidden,true)});
test('RPC failure hides preview',async()=>{const {ctx,el}=mock();ctx.__sb.rpc=async()=>({error:'offline'});ctx.hdmAdsEditorialOpen();await settle();assert.equal(el('ads-preview-slot').hidden,true)});
test('logout blocks stale result',async()=>{const {ctx,el}=mock();ctx.hdmAdsEditorialOpen();ctx.logoutToAuthChoice();await settle();assert.equal(el('ads-preview-slot').hidden,true)});
test('failed withdrawal stays hidden',async()=>{const {ctx,el}=mock();ctx.hdmAdsEditorialOpen();await settle();el('ads-consent-choice').checked=false;ctx.__sb.rpc=async(n)=>n==='hdm_ads_preview_consent'?{error:'offline'}:{data:{enabled:true,consent:true}};await ctx.hdmAdsConsentSave(el('ads-consent-choice'));assert.equal(el('ads-preview-slot').hidden,true)});
test('no external ad script',()=>assert.equal(/adsbygoogle|pagead2\.googlesyndication\.com/.test(html),false));
