// DRAFT: generates an offline candidate from the exact reviewed source. Never overwrites input.
import fs from 'node:fs';
import path from 'node:path';
const [input,output]=process.argv.slice(2);
if(!input||!output||path.resolve(input)===path.resolve(output))throw new Error('Usage: node prepare-frontend.mjs index.html review-candidate.html');
const pairs=[
  [
    "חינם — ₪0: צפייה בפרופילים ובתמונות והצגת רמת התאמה (ללא הסבר); שליחה וקבלה של 🎯 ללא הגבלה; ללא צ׳אטים (פתיחת צ׳אט לאחר התאמה הדדית — במסלול בתשלום).",
    "חינם — ₪0: צפייה בפרופילים ובתמונות, הצגת רמת התאמה (ללא הסבר), עד 20 סימוני 🎯 חדשים ביום (מתחדשים בחצות לפי שעון ישראל), וצ׳אט ללא הגבלה לאחר התאמה הדדית."
  ],
  [
    "בסיסי — ₪29.90 לחודש: הצגת רמת התאמה (ללא הסבר); שליחת 🎯 ופתיחת צ׳אט לאחר סימון הדדי; עד 5 שיחות חדשות בכל חודש חיוב; הודעות ללא הגבלה בשיחות קיימות כל עוד המנוי פעיל.",
    "בסיסי — ₪29.90 לחודש: הצגת רמת התאמה (ללא הסבר), סימוני 🎯 ללא הגבלה וצ׳אט ללא הגבלה לאחר התאמה הדדית."
  ],
  [
    "'שליחה וקבלה של 🎯 ללא הגבלה', 'ללא צ׳אטים — לאחר התאמה הדדית מצטרפים למסלול בתשלום כדי לדבר'",
    "'עד 20 סימוני 🎯 חדשים ביום', 'צ׳אט ללא הגבלה לאחר התאמה הדדית'"
  ],
  [
    "'שליחת 🎯 ופתיחת צ׳אט רק לאחר סימון הדדי', 'עד 5 שיחות חדשות בכל חודש חיוב', 'הודעות ללא הגבלה בשיחות קיימות כל עוד המנוי פעיל'",
    "'שליחת 🎯 ללא הגבלה', 'צ׳אט ללא הגבלה לאחר סימון הדדי'"
  ],
  [
    "free:  { target: true,  chat: false, chatLimit: 0,",
    "free:  { target: true,  chat: true,  chatLimit: null,"
  ],
  [
    "basic: { target: true,  chat: true,  chatLimit: 5,",
    "basic: { target: true,  chat: true,  chatLimit: null,"
  ],
  [
    "return HDM_PLAN_FEATURES[hdmEnt.plan] || HDM_PLAN_FEATURES.free;",
    "return Object.assign({}, HDM_PLAN_FEATURES[hdmEnt.plan] || HDM_PLAN_FEATURES.free, {chat: hdmEnt.canChat === true, chatLimit: hdmEnt.chatsLimit});"
  ],
  [
    "HDM_(PLAN_REQUIRED|CHAT_LIMIT|PLAN_INACTIVE)",
    "HDM_(PLAN_REQUIRED|CHAT_LIMIT|PLAN_INACTIVE|LIKE_LIMIT)"
  ],
  [
    "    if(code === 'HDM_CHAT_LIMIT') return 'נוצלו 5 השיחות החדשות",
    "    if(code === 'HDM_LIKE_LIMIT') return 'נוצלו 20 סימוני 🎯 להיום. המכסה מתחדשת בחצות. במסלול בסיסי ומעלה אפשר לסמן ללא הגבלה';\n    if(code === 'HDM_CHAT_LIMIT') return 'נוצלו 5 השיחות החדשות"
  ],
  [
    "🔒 צ׳אט לאחר התאמה הדדית — במסלול בתשלום",
    "עד 20 סימוני 🎯 ביום · לשדרוג למסלול ללא הגבלה"
  ],
  [
    "((typeof hdmPlanId === 'function' && hdmPlanId() === 'free') ? '❤️ התאמה הדדית — הצטרפו למסלול בתשלום כדי לדבר' : 'עוד לא נשלחו הודעות')",
    "'❤️ התאמה הדדית — עוד לא נשלחו הודעות'"
  ],
  [
    "      if(plan === 'basic'){\n        cur += '<br>שיחות חדשות החודש:",
    "      if(e.chatsLimit != null && plan === 'basic'){\n        cur += '<br>שיחות חדשות החודש:"
  ],
  [
    "if(title && !listViewerId && (plan === 'basic' || plan === 'free'))",
    "if(title && !listViewerId && (plan === 'free' || (plan === 'basic' && e.chatsLimit != null)))"
  ],
  [
    "🔒 הצ׳אט זמין במסלולים בתשלום. יש התאמה הדדית? הצטרפו כדי להתחיל לדבר — <b>לצפייה במסלולים</b>",
    "צ׳אט חינם לאחר התאמה הדדית · עד 20 סימוני 🎯 ביום — <b>לצפייה במסלולים</b>"
  ]
];
pairs.push(["      row.addEventListener('click', function(){\n        if(!canOpen) return;\n        stopChatsListListening();\n        var partnerId = listViewerId ? listViewerId : r.id;   // מבחינתי: עם מי השיחה","      row.addEventListener('click', async function(){\n        if(!canOpen) return;\n        var partnerId = listViewerId ? listViewerId : r.id;\n        var owner = myId;\n        // Existing mutual likes from before the upgrade may not have a chat document yet.\n        if(!listViewerId){\n          try{ await window.__hdmRpc('hdm_open_chat', {p_target: partnerId}); }\n          catch(e){ hdmToast('לא ניתן לפתוח את השיחה כרגע. נסו שוב מאוחר יותר.'); return; }\n          if(owner !== myId) return;\n        }\n        stopChatsListListening();"]);
let source=fs.readFileSync(input,'utf8');
for(const [before,after] of pairs){if(source.split(before).length!==2)throw new Error('Base changed; review: '+before.slice(0,70));source=source.replace(before,after);}
fs.writeFileSync(output,source,{flag:'wx'});
console.log('Draft only; do not serve against production until approved and tested.');
