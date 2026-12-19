const fs=require('fs'), vm=require('vm'), assert=require('assert');
const code=fs.readFileSync('hdm-gallery.js','utf8');
class El {
 constructor(tag='div'){this.tagName=tag.toUpperCase();this.children=[];this.hidden=false;this.attributes={};this.handlers={};this.className='';this.isConnected=true;this.classList={contains:c=>this.className.split(' ').includes(c),add:c=>this.className+=' '+c};}
 append(...xs){for(const x of xs){x.isConnected=true;this.children.push(x)}} after(x){this.sibling=x}
 setAttribute(k,v){this.attributes[k]=String(v)} getAttribute(k){return k==='src'?(this.src||null):this.attributes[k]??null}
 removeAttribute(k){if(k==='src')this.src='';delete this.attributes[k]} addEventListener(k,fn){this.handlers[k]=fn}
 replaceChildren(...xs){this.children=xs}
 set textContent(v){this._text=v;this.children.forEach(c=>c.isConnected=false);this.children=[]}get textContent(){return this._text||''}
 querySelector(tag){return this.children.find(c=>c.tagName===tag.toUpperCase())}
 focus(){} click(){if(this.onclick)this.onclick()}
}
const ids={'screen-match':new El(),'screen-profile':new El(),'match-photo':new El(),'profile-photo-input':new El('input')};
ids['screen-match'].className='active'; ids['screen-profile'].className='';
const doc={head:new El(),body:new El(),hidden:false,activeElement:null,getElementById:id=>ids[id],createElement:t=>new El(t),addEventListener(){}};
let timers=new Map(),i=0,requests=[];
const valid='data:image/jpeg;base64,abcd', second='data:image/jpeg;base64,efgh';
const sb={from(table){assert.equal(table,'hdm_profile_gallery');let id;return {select(){return this},eq(key,v){id=v;return this},order(){requests.push(id);return Promise.resolve({data:[{slot:1,photo:valid},{slot:2,photo:second}]})}}}};
class FakeImage{set src(v){this.onload?.()}}
class FakeAudio{constructor(){this.paused=true}addEventListener(){}async play(){this.paused=false}pause(){this.paused=true}}
const ctx={document:doc,window:null,myId:'me',currentMatchId:'A',currentMatchData:{},cardPhotoToken:0,Image:FakeImage,Audio:FakeAudio,confirm:()=>true,console,Date,Promise,Set,clearTimeout:n=>timers.delete(n),setTimeout:(fn,delay)=>{assert.equal(delay,4000);timers.set(++i,fn);return i},matchMedia:()=>({matches:false}),addEventListener(){},__sb:sb};
ctx.window=ctx;vm.createContext(ctx);
vm.runInContext("function applyCardPhoto(s){document.getElementById('match-photo').textContent=s||''} function showCardPhoto(id,d){applyCardPhoto('https://example.invalid/'+id+'.jpg')} function renderNoMoreMatches(){} function go(id){document.getElementById('screen-match').className=id==='screen-match'?'active':'';document.getElementById('screen-profile').className=id==='screen-profile'?'active':''} async function openMyProfile(){go('screen-profile')}",ctx);
vm.runInContext(code,ctx);
const child=cls=>ids['match-photo'].children.find(x=>x.className===cls), tick=()=>new Promise(r=>setImmediate(r));
(async()=>{await tick();await tick();assert.equal(requests[0],'A');assert.equal(child('hdmg-bars').children.length,3);assert.equal(child('hdmg-layer').querySelector('img').src,'https://example.invalid/A.jpg');assert.equal(timers.size,1);[...timers.values()][0]();assert.equal(child('hdmg-layer').querySelector('img').src,valid);ctx.currentMatchId='B';ctx.showCardPhoto('B',{});await tick();await tick();assert.equal(child('hdmg-layer').querySelector('img').src,'https://example.invalid/B.jpg');assert.equal(requests.at(-1),'B');ctx.go('screen-profile');assert.equal(child('hdmg-layer').hidden,true);assert.equal(timers.size,0);assert.equal(child('hdmg-layer').querySelector('img').src,'');await ctx.openMyProfile();assert.equal(ids['profile-photo-input'].sibling.hidden,false);assert.equal(requests.at(-1),'me');console.log('PASS: isolated gallery integration logic, per-profile lookup, autoplay, change profile, clear on exit, optional photos editor. Mock backend only.')})().catch(e=>{console.error(e);process.exitCode=1});
