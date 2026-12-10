#!/usr/bin/env bash
# =====================================================================
# חיים דרך מספרים — בדיקת 26_production_broadcast.sql (דיוור מרוכז) על מסד מקומי זמני בלבד. בלי Supabase, בלי סודות, בלי מיילים.
#   1. מסד שמדמה את Production: 01 → 07 → 08 → 09 → 14 → 17 → 20(card) → 20(לוח ניהול) → 22 → 25, ומנוי Plus ידני
#   2. 26 עובר: רק טבלאות/פונקציות חדשות, טיוטה אחת, אף משתמש לא מאושר לדיוור; מנויים/מסלולים/נתונים ללא שינוי
#   3. הרצה חוזרת נעצרת בלי שינוי
#   4. 54 — בדיקות התנהגות (הרשאות, ספירה, ניסיון, אישור, כפילויות, הסרה, מגבלה יומית, היסטוריה); 52 עדיין עובר
# =====================================================================
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; ROOT="$(cd "$HERE/../.." && pwd)"
PGBIN="${PGBIN:-$(ls -d /usr/lib/postgresql/*/bin 2>/dev/null | sort -V | tail -1)}"
WORK="$(mktemp -d)"; PORT="${PGPORT_LOCAL:-54394}"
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
F26="$ROOT/supabase/production/26_production_broadcast.sql"

"${P[@]}" -c 'create database prod'
"${P[@]}" -d prod -f "$HERE/local_supabase_mock.sql" >/dev/null 2>&1
"${P[@]}" -d prod >/dev/null <<'SQL'
create table public.docs (collection text not null, id text not null, data jsonb not null default '{}'::jsonb, primary key (collection,id));
alter table public.docs enable row level security;
insert into public.docs values ('profiles','owner1','{"name":"Owner Test","birthdate":"1980-01-01"}');
create table auth.sessions (id uuid primary key default gen_random_uuid(), user_id uuid, created_at timestamptz default now(), updated_at timestamptz default now());
SQL
"${P[@]}" -d prod -f "$ROOT/supabase/age_gate.sql" >/dev/null 2>&1
python3 "$HERE/build_production_billing_sql.py" >/dev/null
# לוח הניהול (20) מוסיף את הבעלים לפי טביעת המייל שלו — במסד המקומי אין אותו, ולכן רק בדיקת "נמצא בעלים" מושמטת כאן
sed -e "s/  if (select count(\*) from public.hdm_admins) < 1 then raise exception 'עצירה: חשבון הבעלים לא נמצא.'; end if;//" \
  "$ROOT/supabase/production/20_production_admin_panel.sql" > "$WORK/20_admin_local.sql"
for f in 01_production_migration 07_production_plus_no_extended 08_production_billing 09_production_terms_paid_plans 14_production_vip_soon 17_production_billing_customers 20_production_card_sweep LOCAL20 22_production_free_match_level 25_production_free_target; do
  FILE="$ROOT/supabase/production/$f.sql"; [ "$f" = LOCAL20 ] && FILE="$WORK/20_admin_local.sql"
  "${P[@]}" -d prod -f "$FILE" >"$WORK/$f.out" 2>&1 || bad "בסיס $f" "$(grep -E 'ERROR|עצירה' "$WORK/$f.out" | head -2)"
done
q "insert into public.hdm_subscriptions (profile_id, plan, status, period_anchor, current_period_end, source, note) values ('owner1','plus','active',now(),null,'manual','Plus ידני ללא הגבלה')" >/dev/null
SUBS=$(q "select md5(string_agg(to_jsonb(s)::text, ',' order by profile_id)) from public.hdm_subscriptions s")
DOCS=$(q "select md5(string_agg(collection||'|'||id||'|'||data::text, ',' order by collection, id)) from public.docs")
PLANS=$(q "select md5(string_agg(to_jsonb(p)::text, ',' order by plan)) from public.hdm_plans p")

if "${P[@]}" -d prod -f "$F26" >"$WORK/26.out" 2>&1; then ok "26 עבר"; else bad "26 עבר" "$(grep -E 'ERROR|עצירה' "$WORK/26.out" | head -2)"; fi
check "טיוטה ראשונה אחת בלבד, לא נשלחה" "1|draft|all|0" "$(q "select count(*)||'|'||min(status)||'|'||min(audience)||'|'||(select count(*) from public.hdm_broadcast_recipients) from public.hdm_broadcasts")"
check "הכותרת של הטיוטה" "❤️ מתנה חדשה בחיים דרך מספרים – לייקים בחינם וללא הגבלה!" "$(q "select subject from public.hdm_broadcasts")"
check "אף משתמש לא מאושר לדיוור" "0" "$(q "select count(*) from public.hdm_marketing_prefs where opted_in")"
check "מנויים (כולל Plus ידני) ללא שינוי" "$SUBS" "$(q "select md5(string_agg(to_jsonb(s)::text, ',' order by profile_id)) from public.hdm_subscriptions s")"
check "מסלולים ומחירים ללא שינוי" "$PLANS" "$(q "select md5(string_agg(to_jsonb(p)::text, ',' order by plan)) from public.hdm_plans p")"
check "docs ללא שינוי" "$DOCS" "$(q "select md5(string_agg(collection||'|'||id||'|'||data::text, ',' order by collection, id)) from public.docs")"
check "אנונימי לא יכול לשלוח / לספור" "false|false|true" "$(q "select has_function_privilege('anon','public.hdm_admin_broadcast_send(bigint,int)','execute')||'|'||has_function_privilege('anon','public.hdm_admin_broadcast_count(text)','execute')||'|'||has_function_privilege('anon','public.hdm_marketing_unsubscribe(uuid,text)','execute')")"
check "האפליקציה לא יכולה לתפוס נמענים לשליחה" "false" "$(q "select has_function_privilege('authenticated','public.hdm_broadcast_claim_v2(int)','execute')::text")"
OUT=$("${P[@]}" -d prod -f "$F26" 2>&1) || true
check "הרצה חוזרת נעצרת" "1" "$(echo "$OUT" | grep -c 'כבר מותקנת')"
F27="$ROOT/supabase/production/27_production_broadcast_kinds.sql"
q "insert into public.hdm_broadcast_recipients (broadcast_id, user_id) select 1, gen_random_uuid() where false" >/dev/null
if "${P[@]}" -d prod -f "$F27" >"$WORK/27.out" 2>&1; then ok "27 (שירות/שיווקי) עבר"; else bad "27 עבר" "$(grep -E 'ERROR|עצירה' "$WORK/27.out" | head -2)"; fi
check "27: הטיוטה הפכה להודעת שירות בלי עידוד למנוי" "service|draft|0" "$(q "select kind||'|'||status||'|'||(case when body_text like '%מנוי%' or body_text like '%הצטרפו%' then 1 else 0 end) from public.hdm_broadcasts where id = 1")"
check "27: מנויים ללא שינוי" "$SUBS" "$(q "select md5(string_agg(to_jsonb(s)::text, ',' order by profile_id)) from public.hdm_subscriptions s")"
check "27: הגרסה הקודמת של השולח לא יכולה לפעול" "t" "$(q "select (to_regprocedure('public.hdm_broadcast_claim_v2(int)') is null)::text" | cut -c1)"
OUT=$("${P[@]}" -d prod -f "$F27" 2>&1) || true
check "27: הרצה חוזרת נעצרת" "1" "$(echo "$OUT" | grep -c 'כבר הותקן')"
for t in 54_staging_broadcast_tests 56_staging_broadcast_kinds_tests 52_staging_free_target_tests; do
  T=$("${P[@]}" -d prod -At -c "set hdm.local_test = on" -f "$ROOT/supabase/staging_secure/$t.sql" 2>&1) || true
  echo "$T" | grep '❌' || true
  SUM=$(echo "$T" | grep -o 'עברו [0-9]* מתוך [0-9]*' | tail -1); N=$(echo "$SUM" | awk '{print $2}'); M=$(echo "$SUM" | awk '{print $4}')
  if [ -n "$N" ] && [ "$N" = "$M" ]; then ok "$t: $SUM"; else bad "$t" "${SUM:-$(echo "$T" | grep ERROR | head -2)}"; fi
done
echo "סיכום: עברו $PASS מתוך $((PASS+FAIL))"
[ $FAIL -eq 0 ]
