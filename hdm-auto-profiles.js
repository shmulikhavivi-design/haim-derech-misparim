/* Presentation only: automatic browsing of the existing eligible-match queue.
 * Never creates, skips, likes, reports, or writes a profile on its own.
 */
(function(){
'use strict';
if(window.__hdmAutoProfilesV1||typeof showCardAt!=='function')return;
const screen=document.getElementById('screen-match'), card=document.getElementById('match-card');
const toolbar=screen&&screen.querySelector('.hdm-pv-tools');
if(!screen||!card||!toolbar)return;
window.__hdmAutoProfilesV1=true;
const style=document.createElement('style');
style.textContent=`
.hdm-auto-toggle{height:44px;min-width:70px;width:auto;padding:0 9px;gap:4px;display:flex;align-items:center;justify-content:center;font-size:12px;font-weight:700;white-space:nowrap;font-family:inherit}
.hdm-auto-toggle:disabled{opacity:.5;cursor:default}
.hdm-auto-toggle[hidden]{display:none!important}
.hdm-auto-toggle[aria-pressed="true"]{background:#efd39c;color:#172038}
@media(max-width:330px){.hdm-auto-toggle{min-width:58px;font-size:11px;padding:0 6px}}
`;
document.head.append(style);
const toggle=document.createElement('button');toggle.type='button';toggle.className='hdm-pv-control hdm-auto-toggle';toggle.hidden=true;toolbar.append(toggle);
let wanted=false,initialized=false;
let timer=null,owner=null,wasActive=false,renderId=null,renderIndex=-1;
const overlays='.hdm-layer.open,.signup.open,.hdm-sheet-back.open,.hdm-pv-modal[open],#intro-screen:not(.intro-hide)';
function queue(){return typeof matchQueue!=='undefined'&&Array.isArray(matchQueue)?matchQueue:[]}
function signedIn(){return typeof myId!=='undefined'&&myId&&!window.__loggedOut?myId:null}
function current(){return typeof currentMatchId!=='undefined'?currentMatchId:null}
function position(){return typeof matchQueueIndex==='number'?matchQueueIndex:-1}
function onScreen(){return screen.classList.contains('active')&&!!signedIn()}
function blocked(){return document.hidden||!!document.querySelector(overlays)||!!window.__hdmAgeGateOpen||!!window.__hdmPhotoGateOpen}
function busy(){return (typeof cardNavBusy!=='undefined'&&cardNavBusy)||(typeof targetBusy!=='undefined'&&targetBusy)}
function eligible(){const list=queue(),i=position();return onScreen()&&!blocked()&&list.length>1&&i>=0&&i<list.length&&!!current()&&list[i].id===current()}
function stopTimer(){if(timer!==null){clearTimeout(timer);timer=null}}
function update(){const list=queue();toggle.hidden=!(onScreen()&&current()&&list.length>1);toggle.setAttribute('aria-pressed',String(wanted));toggle.setAttribute('aria-label',wanted?'עצירת מעבר אוטומטי בין פרופילים':'הפעלת מעבר אוטומטי בין פרופילים');toggle.textContent=wanted?'Ⅱ עצירה':'▶ מצגת'}
function pause(){wanted=false;stopTimer();update()}
function schedule(){stopTimer();update();if(!wanted||!eligible())return;const me=signedIn(),id=current(),i=position();timer=setTimeout(function(){
 timer=null;if(!wanted||!eligible()||me!==signedIn()||id!==current()||i!==position()){schedule();return}
 if(busy()){schedule();return}
 const list=queue();if(list.length<2)return;
 // Use exactly the existing synchronous renderer, which re-checks self, age and gender filters.
 // No simulated skip, target, API call or interaction with likes.
 try{showCardAt((i+1)%list.length)}catch(e){pause();return}
 schedule()
 },4000)}
function sync(){
 const me=signedIn(),active=onScreen();
 if(me!==owner){owner=me;renderId=null;renderIndex=-1;initialized=false;wanted=false;wasActive=false;stopTimer()}
 if(wasActive&&!active&&initialized)pause();
 wasActive=active;
 if(!active){stopTimer();update();return}
 if(blocked()){if(initialized&&wanted)pause();else update();return}
 if(!initialized){initialized=true;wanted=!window.matchMedia('(prefers-reduced-motion: reduce)').matches}
 const id=current(),i=position();
 if(renderId!==id||renderIndex!==i){renderId=id;renderIndex=i;schedule()}
 else if(wanted&&timer===null)schedule();else update();
}
toggle.addEventListener('pointerdown',e=>e.stopPropagation());
toggle.addEventListener('click',e=>{e.stopPropagation();if(wanted){pause();return}wanted=true;schedule()});
function interaction(e){if(toggle===e.target||toggle.contains(e.target))return;const musicControl=e.target&&e.target.closest&&e.target.closest('.hdm-pv-control[aria-label*="מוזיקת רקע"]');if(musicControl)return;if(onScreen())pause()}
['pointerdown','touchstart','click','keydown','focusin','wheel'].forEach(name=>screen.addEventListener(name,interaction,{capture:true,passive:name==='touchstart'||name==='wheel'}));
const baseShow=showCardAt;showCardAt=function(){const result=baseShow.apply(this,arguments);sync();return result};
if(typeof navCard==='function'){const baseNav=navCard;navCard=function(){pause();return baseNav.apply(this,arguments)}}
if(typeof onTargetClick==='function'){const baseTarget=onTargetClick;onTargetClick=function(){pause();return baseTarget.apply(this,arguments)}}
const obs=new MutationObserver(sync);
obs.observe(screen,{attributes:true,attributeFilter:['class']});
for(const el of document.querySelectorAll('.hdm-layer,.signup,.hdm-sheet-back,.hdm-pv-modal,#intro-screen'))obs.observe(el,{attributes:true,attributeFilter:['class','open','aria-hidden']});
const photo=document.getElementById('match-photo');if(photo){let lastPhoto=photo.style.backgroundImage;new MutationObserver(()=>{const next=photo.style.backgroundImage;if(next!==lastPhoto){lastPhoto=next;if(wanted&&eligible()&&next)schedule()}}).observe(photo,{attributes:true,attributeFilter:['style']})}
document.addEventListener('visibilitychange',()=>{if(document.hidden)pause();else sync()});
window.addEventListener('pagehide',pause);
sync()
})();
