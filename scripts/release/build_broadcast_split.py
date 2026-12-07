#!/usr/bin/env python3
# בונה מ-26_production_broadcast.sql את שני חלקי ההתקנה הידנית (כל אחד טרנזקציה עצמאית):
#   26a — טבלאות, פונקציות, הרשאות   |   26b — הטיוטה הראשונה + וידוא שהשליחה האוטומטית כבויה + סימון גרסה
import pathlib
R = pathlib.Path(__file__).resolve().parents[2] / 'supabase/production'
s = (R / '26_production_broadcast.sql').read_text(encoding='utf-8')
i7 = s.index("-- ---------------------------------------------------------------------\n-- 7. הטיוטה הראשונה")
i9 = s.index("-- ---------------------------------------------------------------------\n-- 9. בדיקות אחרי")
ib = s.index("begin;\n")
CHECK_PERMS = """  if has_function_privilege('anon', 'public.hdm_admin_broadcast_send(bigint, int)', 'execute')
     or has_function_privilege('authenticated', 'public.hdm_broadcast_claim_v2(int)', 'execute')
     or has_function_privilege('authenticated', 'public.hdm_broadcast_begin(bigint)', 'execute')
     or has_function_privilege('anon', 'public.hdm_broadcast_eligible(text)', 'execute')
     or has_function_privilege('authenticated', 'public.hdm_broadcast_eligible(text)', 'execute')
     or not has_function_privilege('anon', 'public.hdm_marketing_unsubscribe(uuid, text)', 'execute') then
    raise exception 'עצירה: הרשאות לא נכונות.';
  end if;
"""
A = ("-- =====================================================================\n"
     "-- PR #51 — התקנה חלק א׳ מתוך ב׳: טבלאות, פונקציות והרשאות (בלי טיוטה; שליחה אוטומטית כבויה).\n"
     "-- נבנה אוטומטית מ-26_production_broadcast.sql (scripts/release/build_broadcast_split.py).\n"
     "-- טרנזקציה עצמאית (\"הכול או כלום\"). לא שולח מיילים. אף משתמש לא מאושר לדיוור.\n"
     "-- לא משנה מנויים, Plus ידני, מסלולים, משתמשים, פרופילים, שיחות או מנהלים — ונעצר בלי לשמור כלום אם משהו כזה משתנה.\n"
     "-- הרצה חוזרת נעצרת (\"כבר מותקנת\").\n"
     "-- =====================================================================\n"
     + s[ib:i7] +
     "-- ---------------------------------------------------------------------\n-- בדיקות אחרי (נכשל = הכול מתבטל)\n"
     "-- ---------------------------------------------------------------------\n"
     "do $$\ndeclare b hdm_bc_pre%rowtype;\nbegin\n  select * into b from hdm_bc_pre;\n"
     "  if b.u <> (select count(*) from auth.users) or b.d <> (select count(*) from public.docs) then raise exception 'עצירה: משתמשים / נתונים השתנו.'; end if;\n"
     "  if b.s is distinct from (select md5(coalesce(string_agg(to_jsonb(s)::text, ',' order by s.profile_id), '')) from public.hdm_subscriptions s) then raise exception 'עצירה: מנויים השתנו.'; end if;\n"
     "  if b.p is distinct from (select md5(coalesce(string_agg(to_jsonb(p)::text, ',' order by p.plan), '')) from public.hdm_plans p) then raise exception 'עצירה: מסלולים השתנו.'; end if;\n"
     "  if b.a <> (select count(*) from public.hdm_admins) then raise exception 'עצירה: מנהלים השתנו.'; end if;\n"
     "  if (select count(*) from public.hdm_marketing_prefs) <> 0 or (select count(*) from public.hdm_broadcasts) <> 0\n"
     "     or (select count(*) from public.hdm_broadcast_recipients) <> 0 then raise exception 'עצירה: נוצרו נתונים (לא אמור בשלב הזה).'; end if;\n"
     + CHECK_PERMS + "end $$;\ncommit;\n\n"
     "select 'חלק א׳ הותקן' as status,\n"
     "  (select count(*) from pg_proc where pronamespace = 'public'::regnamespace and proname like any (array['hdm_marketing_%','hdm_admin_broadcast_%','hdm_broadcast_%'])) as functions,\n"
     "  (select count(*) from information_schema.tables where table_schema = 'public' and table_name in ('hdm_marketing_prefs','hdm_broadcasts','hdm_broadcast_recipients','hdm_broadcast_settings')) as tables;\n")
B = ("-- =====================================================================\n"
     "-- PR #51 — התקנה חלק ב׳ מתוך ב׳: הטיוטה הראשונה (טיוטה בלבד, לא נשלחת) + וידוא ששליחה אוטומטית כבויה + סימון גרסה.\n"
     "-- נבנה אוטומטית מ-26_production_broadcast.sql (scripts/release/build_broadcast_split.py).\n"
     "-- להריץ רק אחרי שחלק א׳ הצליח. טרנזקציה עצמאית (\"הכול או כלום\"). לא שולח מיילים. הרצה חוזרת נעצרת.\n"
     "-- =====================================================================\n"
     "begin;\ndo $$ begin\n"
     "  if to_regclass('public.hdm_release_marker') is null and to_regclass('public.hdm_staging_marker') is null then\n"
     "    raise exception 'עצירה: זה לא מסד מאובטח של האפליקציה. שום דבר לא שונה.';\n  end if;\n"
     "  if to_regclass('public.hdm_broadcasts') is null or to_regprocedure('public.hdm_broadcast_begin(bigint)') is null then\n"
     "    raise exception 'עצירה: קודם חלק א׳ (הגרסה המעודכנת). שום דבר לא שונה.';\n  end if;\n"
     "  if exists (select 1 from public.hdm_broadcasts) then\n"
     "    raise exception 'עצירה: חלק ב׳ כבר הותקן (יש כבר טיוטה). שום דבר לא שונה.';\n  end if;\nend $$;\n"
     "create temp table hdm_bc_pre on commit drop as select\n"
     "  (select count(*) from auth.users) u, (select count(*) from public.docs) d,\n"
     "  (select md5(coalesce(string_agg(to_jsonb(s)::text, ',' order by s.profile_id), '')) from public.hdm_subscriptions s) s;\n\n"
     + s[i7:i9] +
     "-- ---------------------------------------------------------------------\n-- בדיקות אחרי (נכשל = הכול מתבטל)\n"
     "-- ---------------------------------------------------------------------\n"
     "do $$\ndeclare b hdm_bc_pre%rowtype; cron_on boolean := false;\nbegin\n  select * into b from hdm_bc_pre;\n"
     "  if b.u <> (select count(*) from auth.users) or b.d <> (select count(*) from public.docs) then raise exception 'עצירה: משתמשים / נתונים השתנו.'; end if;\n"
     "  if b.s is distinct from (select md5(coalesce(string_agg(to_jsonb(s)::text, ',' order by s.profile_id), '')) from public.hdm_subscriptions s) then raise exception 'עצירה: מנויים השתנו.'; end if;\n"
     "  if to_regclass('cron.job') is not null then\n"
     "    execute 'select exists (select 1 from cron.job where jobname = ''hdm-broadcast-mailer'')' into cron_on;\n"
     "    if cron_on then raise exception 'עצירה: שליחה אוטומטית אמורה להיות כבויה.'; end if;\n  end if;\n"
     "  if (select count(*) from public.hdm_marketing_prefs where opted_in) <> 0 then raise exception 'עצירה: אף משתמש לא אמור להיות מאושר לדיוור.'; end if;\n"
     "  if (select count(*) from public.hdm_broadcasts) <> 1 or (select count(*) from public.hdm_broadcasts where status <> 'draft') <> 0\n"
     "     or (select count(*) from public.hdm_broadcast_recipients) <> 0 then\n"
     "    raise exception 'עצירה: אמורה להיות טיוטה אחת בלבד, בלי נמענים.';\n  end if;\nend $$;\n"
     "do $$ begin\n  if to_regclass('public.hdm_release_marker') is not null then\n"
     "    insert into public.hdm_release_marker (version, note) values ('production_broadcast_v1', 'דיוור מרוכז מלוח הניהול (טיוטה ראשונה בלבד, שליחה אוטומטית כבויה)');\n"
     "  end if;\nend $$;\ncommit;\n\n"
     "select id, status, audience, subject from public.hdm_broadcasts order by id;\n")
(R / '26a_production_broadcast_part1.sql').write_text(A, encoding='utf-8')
(R / '26b_production_broadcast_part2.sql').write_text(B, encoding='utf-8')
print('ok')
