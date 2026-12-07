#!/usr/bin/env bash
# =====================================================================
# חיים דרך מספרים — בדיקת 25_production_free_target.sql על מסד מקומי זמני בלבד (בלי Supabase, בלי סודות).
#   1. מסד שמדמה את Production: 01 → 07 → 08 → 09 → 14 → 17 → 20(card) → 22, ומנוי Plus ידני ללא הגבלת זמן
#   2. 25 עובר, הרצה חוזרת לא משנה כלום, ונעצר על כלל הרשאה לא צפוי
#   3. 52 — בדיקות התנהגות (🎯 חינם, אין צ'אט, אין קריאה, Plus ידני ללא שינוי)
#   4. בדיקות קיימות (25_billing_morning, 33_card_flow) עדיין עוברות
# =====================================================================
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; ROOT="$(cd "$HERE/../.." && pwd)"
PGBIN="${PGBIN:-$(ls -d /usr/lib/postgresql/*/bin 2>/dev/null | sort -V | tail -1)}"
WORK="$(mktemp -d)"; PORT="${PGPORT_LOCAL:-54393}"
RUNAS=(); [ "$(id -u)" = 0 ] && { chown -R postgres "$WORK"; RUNAS=(su postgres -c); }
run(){ if [ ${#RUNAS[@]} -gt 0 ]; then "${RUNAS[@]}" "$*"; else bash -c "$*"; fi; }
run "$PGBIN/initdb -D $WORK/data -U postgres --auth=trust -E UTF8 --locale=C.UTF-8 >/dev/null"
run "$PGBIN/pg_ctl -D $WORK/data -o '-p $PORT -k $WORK -c listen_addresses=' -l $WORK/pg.log -w start >/dev/null"
trap 'run "$PGBIN/pg_ctl -D $WORK/data -m immediate stop >/dev/null" || true; rm -rf "$WORK"' EXIT
P=(psql -h "$WORK" -p "$PORT" -U postgres -X -v ON_ERROR_STOP=1 -q -P pager=off)
PASS=0; FAIL=0
ok(){ PASS=$((PASS+1)); echo "✅ $1"; }
bad(){ FAIL=$((FAIL+1)); echo "❌ $1 — $2"; }
check(){ if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "צפוי [$2], התקבל [$3]"; fi; }
q(){ "${P[@]}" -d prod -At -c "$1" 2>&1; }
F25="$ROOT/supabase/production/25_production_free_target.sql"

"${P[@]}" -c 'create database prod'
"${P[@]}" -d prod -f "$HERE/local_supabase_mock.sql" >/dev/null 2>&1
"${P[@]}" -d prod >/dev/null <<'SQL'
create table public.docs (collection text not null, id text not null, data jsonb not null default '{}'::jsonb, primary key (collection,id));
alter table public.docs enable row level security;
insert into public.docs values ('profiles','owner1','{"name":"Owner Test","birthdate":"1980-01-01"}'), ('profiles','free3','{"name":"Free Test","birthdate":"1991-01-01"}');
SQL
"${P[@]}" -d prod -f "$ROOT/supabase/age_gate.sql" >/dev/null 2>&1
python3 "$HERE/build_production_billing_sql.py" >/dev/null
for f in 01_production_migration 07_production_plus_no_extended 08_production_billing 09_production_terms_paid_plans 14_production_vip_soon 17_production_billing_customers 20_production_card_sweep 22_production_free_match_level; do
  "${P[@]}" -d prod -f "$ROOT/supabase/production/$f.sql" >"$WORK/$f.out" 2>&1 || { bad "בסיס $f" "$(grep -E 'ERROR|עצירה' "$WORK/$f.out" | head -2)"; }
done
q "insert into public.hdm_subscriptions (profile_id, plan, status, period_anchor, current_period_end, source, note) values ('owner1','plus','active',now(),null,'manual','Plus ידני ללא הגבלה')" >/dev/null
SUBS=$(q "select md5(string_agg(to_jsonb(s)::text, ',' order by profile_id)) from public.hdm_subscriptions s")
DOCS=$(q "select md5(string_agg(collection||'|'||id||'|'||data::text, ',' order by collection, id)) from public.docs")
PLANS=$(q "select string_agg(plan||':'||price_agorot||':'||can_target||':'||can_chat, ',' order by sort_order) from public.hdm_plans")
check "לפני: free בלי 🎯" "free:0:false:false,basic:2990:true:true,plus:4890:true:true,vip:7990:true:true" "$PLANS"

if "${P[@]}" -d prod -f "$F25" >"$WORK/25.out" 2>&1; then ok "25 עבר"; else bad "25 עבר" "$(grep -E 'ERROR|עצירה' "$WORK/25.out" | head -2)"; fi
check "אחרי: free עם 🎯, בלי צ'אט; שאר המסלולים והמחירים ללא שינוי" "free:0:true:false,basic:2990:true:true,plus:4890:true:true,vip:7990:true:true" "$(q "select string_agg(plan||':'||price_agorot||':'||can_target||':'||can_chat, ',' order by sort_order) from public.hdm_plans")"
check "מנויים (כולל Plus ידני) ללא שינוי" "$SUBS" "$(q "select md5(string_agg(to_jsonb(s)::text, ',' order by profile_id)) from public.hdm_subscriptions s")"
check "Plus ידני: עדיין plus" "plus" "$(q "select public.hdm_plan_of('owner1')")"
check "docs ללא שינוי" "$DOCS" "$(q "select md5(string_agg(collection||'|'||id||'|'||data::text, ',' order by collection, id)) from public.docs")"
check "כלל הקריאה החדש" "((collection = 'chats'::text) AND hdm_pair_has(id, hdm_me()) AND hdm_my_can_chat())" "$(q "select qual from pg_policies where policyname='chats_read'")"
if "${P[@]}" -d prod -f "$F25" >"$WORK/25b.out" 2>&1; then ok "הרצה חוזרת עוברת בלי שינוי"; else bad "הרצה חוזרת" "$(grep -E 'ERROR|עצירה' "$WORK/25b.out" | head -2)"; fi
T=$("${P[@]}" -d prod -At -c "set hdm.local_test = on" -f "$ROOT/supabase/staging_secure/52_staging_free_target_tests.sql" 2>&1) || true
echo "$T" | grep '❌' || true
SUM=$(echo "$T" | grep -o 'עברו [0-9]* מתוך [0-9]*' | tail -1); N=$(echo "$SUM" | awk '{print $2}'); M=$(echo "$SUM" | awk '{print $4}')
if [ -n "$N" ] && [ "$N" = "$M" ]; then ok "52: $SUM"; else bad "52" "$SUM"; fi
for t in 25_staging_billing_morning_tests 33_staging_card_flow_tests; do
  T=$("${P[@]}" -d prod -At -f "$ROOT/supabase/staging_secure/$t.sql" 2>&1) || true
  SUM=$(echo "$T" | grep -o 'עברו [0-9]* מתוך [0-9]*' | tail -1); N=$(echo "$SUM" | awk '{print $2}'); M=$(echo "$SUM" | awk '{print $4}')
  if [ -n "$N" ] && [ "$N" = "$M" ]; then ok "$t: $SUM"; else bad "$t" "$SUM"; fi
done
"${P[@]}" -d prod -q -c "drop policy chats_read on public.docs; create policy chats_read on public.docs for select to authenticated using (collection = 'chats')"
OUT=$("${P[@]}" -d prod -f "$F25" 2>&1) || true
check "כלל הרשאה לא צפוי — נעצר" "1" "$(echo "$OUT" | grep -c 'שונה ממה שצפוי')"
echo "סיכום: עברו $PASS מתוך $((PASS+FAIL))"
[ $FAIL -eq 0 ]
