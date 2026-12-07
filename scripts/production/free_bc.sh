#!/usr/bin/env bash
# =====================================================================
# 7.12.2026 — 🎯 בחינם (25) ודיוור מרוכז (26 + hdm-broadcast-mailer). הבעלים אישר: פיתוח, בדיקות ופרסום.
#   pubcheck   — בלי סודות: קריאה ציבורית של hdm_plans (מפתח ציבורי) + בדיקת האתר. לא משנה כלום.
#   ftrehearse — 25 בתוך עסקה שמבוטלת (rollback): כל בדיקות העצירה רצות, Production לא משתנה.
#   ftapply    — 25 באמת, ואימות.
#   bcrehearse — 26 בתוך עסקה שמבוטלת.
#   bcapply    — 26 באמת (טבלאות ופונקציות חדשות, טיוטה בלבד), ואימות.
#   fnbc       — פריסת hdm-broadcast-mailer מהקוד הנעול $FN_SHA, בלי לשנות סודות; אימות שהפונקציה עונה 401 בלי הרשאה.
#   bcstate    — קריאה בלבד: מצב הדיוור.
# לא שולח מיילים, לא מחייב, לא משנה מנויים/משתמשים.
# =====================================================================
FN_SHA=0da39fd
A="https://api.supabase.com/v1/projects/$PROD_REF"
PUBKEY='sb_publishable_wwoXFH3xChSfQxHKZEbTKA_t_u5aGMP'
q(){ curl -sS -m 180 -o /tmp/q.json -w '%{http_code}' -X POST -H "Authorization: Bearer $TOK" -H 'Content-Type: application/json' "$A/database/query" -d "$(jq -nc --arg q "$1" '{query:$q}')"; }
PERMS="select string_agg(plan||':'||price_agorot||':'||can_target||':'||can_chat, ' | ' order by sort_order) as p from public.hdm_plans"
STATE="select (select string_agg(plan||':'||price_agorot||':'||can_target||':'||can_chat, ' | ' order by sort_order) from public.hdm_plans) as plans,
  (select qual from pg_policies where schemaname='public' and tablename='docs' and policyname='chats_read') as chats_read,
  (select count(*) from public.hdm_subscriptions where source='manual' and plan='plus' and current_period_end is null and status='active') as manual_plus,
  (select count(*) from public.hdm_subscriptions where public.hdm_plan_of(profile_id) <> 'free') as paid_or_granted,
  (select md5(coalesce(string_agg(to_jsonb(s)::text, ',' order by s.profile_id), '')) from public.hdm_subscriptions s) as subs_md5,
  (select count(*) from auth.users) as users, (select count(*) from public.docs where collection='chats') as chats,
  to_regclass('public.hdm_broadcasts') is not null as bc_installed"
if [ "$MODE" = "pubcheck" ]; then
  C=$(curl -sS -m 30 -o /tmp/p.json -w '%{http_code}' "https://$PROD_REF.supabase.co/rest/v1/hdm_plans?select=plan,price_agorot,can_target,can_chat&order=sort_order" -H "apikey: $PUBKEY")
  ann notice "plans-public" "HTTP $C | $(jq -c '[.[] | "\(.plan):\(.price_agorot):🎯\(.can_target):chat\(.can_chat)"]' /tmp/p.json 2>/dev/null || head -c 300 /tmp/p.json)"
  for u in https://haimderechmisparim.com/ https://haim-derech-misparim.pages.dev/ https://shmulikhavivi-design.github.io/haim-derech-misparim/; do
    H=$(curl -sS -m 30 -L "$u?v=$(date +%s)" || true)
    ann notice "site" "$u | free-target:$(printf '%s' "$H" | grep -c 'HDM_MUTUAL_UPGRADE_MSG') | broadcast:$(printf '%s' "$H" | grep -c 'hdmBcOpen')"
  done
  C=$(curl -sS -m 30 -o /tmp/f.json -w '%{http_code}' -X POST "https://$PROD_REF.supabase.co/functions/v1/hdm-broadcast-mailer" -H 'content-type: application/json' -d '{}')
  ann notice "fn-public" "hdm-broadcast-mailer בלי הרשאה: HTTP $C ($(head -c 80 /tmp/f.json)) — 401 = פרוס ומוגן, 404 = לא פרוס"
  # בדיקת קיום פונקציות במסד בלי להריץ אותן: למשתמש אנונימי אין הרשאה, אז התשובה היא "אין הרשאה" (קיימת) או "לא נמצאה"
  for fn in hdm_admin_broadcast_send:'{"p_id":0,"p_expected_count":0,"p_service_ack":false}' hdm_broadcast_claim_v3:'{"p_limit":0}' hdm_broadcast_claim_v2:'{"p_limit":0}' hdm_admin_broadcast_count:'{"p_audience":"all","p_kind":"service"}' hdm_broadcast_begin:'{"p_id":0}'; do
    N=${fn%%:*}; B=${fn#*:}
    C=$(curl -sS -m 30 -o /tmp/r.json -w '%{http_code}' -X POST "https://$PROD_REF.supabase.co/rest/v1/rpc/$N" -H "apikey: $PUBKEY" -H 'content-type: application/json' -d "$B")
    ann notice "rpc-$N" "HTTP $C $(jq -r '(.code//"")+" "+((.message//"")|.[0:90])' /tmp/r.json 2>/dev/null)"
  done
  ann notice "prod-result" "pubcheck: קריאה בלבד"; exit 0
fi
[ -n "$TOK" ] || stop "חסר טוקן (PRODUCTION_SUPABASE_TOKEN)"
C=$(q "$STATE"); [ "$C" = 201 ] || stop "אין גישה למסד (HTTP $C: $(jq -r '.message//empty' /tmp/q.json | cut -c1-160)) — לא שונה כלום"
BEFORE=$(jq -c '.[0]' /tmp/q.json); ann notice "state-before" "$BEFORE"
run_file(){ # $1 file, $2 rehearse|apply
  local F="$ROOT/supabase/production/$1" BODY
  [ -f "$F" ] || stop "הקובץ $1 לא נמצא"
  if [ "$2" = rehearse ]; then
    BODY=$(sed -e 's/^commit;$/rollback;/' "$F")
    grep -q '^rollback;$' <<<"$BODY" || stop "לא נמצא commit להחלפה"
  else BODY=$(cat "$F"); fi
  C=$(q "$BODY")
  [ "$C" = 201 ] || stop "$1 ($2) נעצר ובוטל במלואו — Production לא השתנה (HTTP $C: $(jq -r '.message//empty' /tmp/q.json | cut -c1-300))"
  ann notice "$2-$1" "✅ HTTP $C | $(head -c 600 /tmp/q.json)"
}
after(){ q "$STATE" >/dev/null; AFTER=$(jq -c '.[0]' /tmp/q.json); ann notice "state-after" "$AFTER"; }
same(){ [ "$(jq -r ".$1" <<<"$BEFORE")" = "$(jq -r ".$1" <<<"$AFTER")" ] && echo ✅ || echo ❌; }
case "$MODE" in
  bcstate)
    q "select (select count(*) from public.hdm_marketing_prefs where opted_in) opted_in, (select jsonb_agg(jsonb_build_object('id',id,'status',status,'subject',subject,'recipients',recipients)) from public.hdm_broadcasts) broadcasts,
         (select count(*) from cron.job where jobname='hdm-broadcast-mailer' and active) cron, (select count(*) from public.hdm_broadcast_recipients) recipients" >/dev/null
    ann notice "bc-state" "$(head -c 900 /tmp/q.json)"; ann notice "prod-result" "bcstate: קריאה בלבד"; exit 0 ;;
  ftrehearse|bcrehearse)
    run_file "$([ "$MODE" = ftrehearse ] && echo 25_production_free_target.sql || echo 26_production_broadcast.sql)" rehearse; after
    [ "$BEFORE" = "$AFTER" ] && ann notice "prod-result" "✅ $MODE: כל הבדיקות עברו, הכול בוטל — Production לא השתנה" || stop "$MODE: המצב השתנה?! $AFTER" ;;
  ftapply)
    run_file 25_production_free_target.sql apply; after
    P=$(jq -r '.plans' <<<"$AFTER"); Q=$(jq -r '.chats_read' <<<"$AFTER")
    OKP=$([ "$P" = "free:0:true:false | basic:2990:true:true | plus:4890:true:true | vip:7990:true:true" ] && echo ✅ || echo "❌ $P")
    OKQ=$([ "$Q" = "((collection = 'chats'::text) AND hdm_pair_has(id, hdm_me()) AND hdm_my_can_chat())" ] && echo ✅ || echo "❌ $Q")
    ann notice "prod-result" "ftapply: מסלולים $OKP | קריאת שיחות $OKQ | מנויים $(same subs_md5) | Plus ידני $(same manual_plus) | משלמים/מוענקים $(same paid_or_granted) | משתמשים $(same users) | שיחות $(same chats)" ;;
  bcapply)
    run_file 26_production_broadcast.sql apply; after
    q "select (select count(*) from public.hdm_marketing_prefs where opted_in) o, (select string_agg(status||':'||subject, ' | ') from public.hdm_broadcasts) b, (select count(*) from public.hdm_broadcast_recipients) r, (select count(*) from cron.job where jobname='hdm-broadcast-mailer' and active) c" >/dev/null
    ann notice "prod-result" "bcapply: $(head -c 500 /tmp/q.json) | מנויים $(same subs_md5) | Plus ידני $(same manual_plus) | מסלולים $(same plans) | משתמשים $(same users)" ;;
  fnbc)
    W=$(mktemp -d); git -C "$W" init -q; git -C "$W" fetch -q https://github.com/shmulikhavivi-design/haim-derech-misparim.git feature/admin-broadcast main || stop "הורדת הקוד נכשלה"
    git -C "$W" checkout -q "$(git -C "$W" rev-parse --verify -q "$FN_SHA^{commit}")" 2>/dev/null || stop "הקוד $FN_SHA לא נמצא"
    NAMES=$(curl -sS -m 30 -H "Authorization: Bearer $TOK" "$A/secrets" | jq -r '[.[].name] | join(",")')
    for n in BREVO_API_KEY MAIL_FROM HDM_CRON_SECRET; do case ",$NAMES," in *",$n,"*) ;; *) stop "חסר סוד פונקציות $n — לא נפרס";; esac; done
    SEC_BEFORE=$(curl -sS -m 30 -H "Authorization: Bearer $TOK" "$A/secrets" | jq -c '[.[] | {name, value}] | sort_by(.name)' | sha256sum | cut -c1-16)
    cd "$W"; export SUPABASE_ACCESS_TOKEN="$TOK"
    OUT=$(supabase functions deploy hdm-broadcast-mailer --project-ref "$PROD_REF" --use-api --no-verify-jwt 2>&1) || { ann error "fn-deploy" "$(echo "$OUT" | grep -vE 'sbp_|eyJ' | tail -6 | tr '\n' ' ')"; stop "הפריסה נכשלה — שום דבר אחר לא שונה"; }
    sleep 6
    SEC_AFTER=$(curl -sS -m 30 -H "Authorization: Bearer $TOK" "$A/secrets" | jq -c '[.[] | {name, value}] | sort_by(.name)' | sha256sum | cut -c1-16)
    C=$(curl -sS -m 30 -o /tmp/f.json -w '%{http_code}' -X POST "https://$PROD_REF.supabase.co/functions/v1/hdm-broadcast-mailer" -H 'content-type: application/json' -d '{}')
    V=$(curl -sS -m 30 -H "Authorization: Bearer $TOK" "$A/functions" | jq -r '[.[] | select(.slug=="hdm-broadcast-mailer") | "v\(.version) \(.status) verify_jwt=\(.verify_jwt)"] | join(",")')
    ann notice "prod-result" "fnbc מקוד $(git rev-parse --short=7 HEAD): $V | בלי הרשאה → HTTP $C (צפוי 401) | סודות ללא שינוי: $([ "$SEC_BEFORE" = "$SEC_AFTER" ] && echo ✅ || echo ❌)" ;;
esac
