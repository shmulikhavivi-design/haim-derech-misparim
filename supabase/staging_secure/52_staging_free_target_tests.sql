-- =====================================================================
-- חיים דרך מספרים — בדיקות: מסלול חינם שולח ומקבל 🎯, בלי צ'אט (אחרי 51_staging_free_target.sql).
-- משתמשים ופרופילים מומצאים בלבד, בלי מיילים ובלי חיובים. הכול מתבטל בסוף — שום דבר לא נשמר.
-- רץ רק על Staging, או על מסד מקומי זמני (set hdm.local_test = on).
-- =====================================================================
begin;
do $$ begin
  if to_regclass('public.hdm_staging_marker') is null and coalesce(current_setting('hdm.local_test', true), '') <> 'on' then
    raise exception 'עצירה: זה לא פרויקט הניסוי. שום דבר לא הורץ.';
  end if;
end $$;
create or replace function pg_temp.as_user(p_uid uuid, p_sql text) returns text language plpgsql as $$
declare r text; begin begin
  perform set_config('request.jwt.claims', json_build_object('sub', p_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', p_uid::text, true); perform set_config('role', 'authenticated', true);
  execute p_sql into r; execute 'reset role'; return 'ok:' || coalesce(r, '');
exception when others then execute 'reset role'; return 'err:' || sqlerrm; end; end $$;
create temp table t_res (n serial, area text, name text, exp text, got text, ok boolean);
create or replace function pg_temp.chk(a text, nm text, e text, g text) returns void language sql as $$
  insert into t_res (area, name, exp, got, ok) values (a, nm, e, g, coalesce(g, '∅') like e) $$;
create or replace function pg_temp.perms(p text) returns text language sql as $$
  select price_agorot || ':' || can_rate || ':' || rating_details || ':' || can_target || ':' || can_chat || ':' || coalesce(monthly_new_chats::text, '∞')
         || ':' || see_who_targeted || ':' || extended_analysis || ':' || limor_discount_pct from public.hdm_plans where plan = p $$;
do $$
declare
  uF uuid := gen_random_uuid(); uF2 uuid := gen_random_uuid(); uB uuid := gen_random_uuid(); uP uuid := gen_random_uuid();
  uV uuid := gen_random_uuid(); uM uuid := gen_random_uuid(); uX uuid := gen_random_uuid();
  F text; F2 text; B text; P text; V text; M text; X text; r text; j jsonb; subs_before text; used_before int;
  req text := public.hdm_required_terms_version();
  pfx text := 'ft' || substr(md5(random()::text), 1, 6);
begin
  insert into auth.users (id, email, aud, role, created_at, raw_user_meta_data)
  select u, pfx || '_' || k || '@example.invalid', 'authenticated', 'authenticated', now(), '{}'::jsonb
    from unnest(array[uF, uF2, uB, uP, uV, uM, uX], array['f','f2','b','p','v','m','x']) as x(u, k);
  insert into public.hdm_consents (user_id, version, source) select u, req, 'signup' from unnest(array[uF, uF2, uB, uP, uV, uM, uX]) u;
  F  := substr(pg_temp.as_user(uF,  'select public.hdm_claim_profile()'), 4); F2 := substr(pg_temp.as_user(uF2, 'select public.hdm_claim_profile()'), 4);
  B  := substr(pg_temp.as_user(uB,  'select public.hdm_claim_profile()'), 4); P  := substr(pg_temp.as_user(uP,  'select public.hdm_claim_profile()'), 4);
  V  := substr(pg_temp.as_user(uV,  'select public.hdm_claim_profile()'), 4); M  := substr(pg_temp.as_user(uM,  'select public.hdm_claim_profile()'), 4);
  X  := substr(pg_temp.as_user(uX,  'select public.hdm_claim_profile()'), 4);
  perform pg_temp.as_user(uF,  format($q$ insert into public.docs values ('profiles', %L, '{"currentName":"חינם","birthdate":"1990-07-03","birthFirstName":"דנה","birthLastName":"כהן"}') returning id $q$, F));
  perform pg_temp.as_user(uF2, format($q$ insert into public.docs values ('profiles', %L, '{"currentName":"חינם 2","birthdate":"1988-09-21","birthFirstName":"עמית","birthLastName":"רז"}') returning id $q$, F2));
  perform pg_temp.as_user(uB,  format($q$ insert into public.docs values ('profiles', %L, '{"currentName":"בסיסי","birthdate":"1986-04-12","birthFirstName":"אבי","birthLastName":"שלום"}') returning id $q$, B));
  perform pg_temp.as_user(uP,  format($q$ insert into public.docs values ('profiles', %L, '{"currentName":"פלוס","birthdate":"1993-03-08","birthFirstName":"גיל","birthLastName":"שקד"}') returning id $q$, P));
  perform pg_temp.as_user(uV,  format($q$ insert into public.docs values ('profiles', %L, '{"currentName":"VIP","birthdate":"1979-08-29","birthFirstName":"רונית","birthLastName":"אור"}') returning id $q$, V));
  perform pg_temp.as_user(uM,  format($q$ insert into public.docs values ('profiles', %L, '{"currentName":"פלוס ידני","birthdate":"1984-02-17","birthFirstName":"מיטל","birthLastName":"לוי"}') returning id $q$, M));
  perform pg_temp.as_user(uX,  format($q$ insert into public.docs values ('profiles', %L, '{"currentName":"פג תוקף","birthdate":"1982-11-05","birthFirstName":"רון","birthLastName":"גל"}') returning id $q$, X));
  perform public.hdm_admin_set_plan(B, 'basic'); perform public.hdm_admin_set_plan(P, 'plus'); perform public.hdm_admin_set_plan(V, 'vip');
  perform public.hdm_admin_set_plan(X, 'basic');
  -- Plus שהוענק ידנית: ללא תפוגה, ללא חיוב, ללא חידוש (כמו מיטל / אלון / אורן ב-Production)
  insert into public.hdm_subscriptions (profile_id, plan, status, period_anchor, current_period_end, source, note)
  values (M, 'plus', 'active', now(), null, 'manual', 'Plus בחינם ללא הגבלת זמן (בדיקה)');
  subs_before := (select md5(string_agg(to_jsonb(s)::text, ',' order by profile_id)) from public.hdm_subscriptions s where profile_id in (B, P, V, M));

  -- ---- הגדרות המסלולים ----
  perform pg_temp.chk('מסלולים', 'חינם — 🎯 פתוח, צ''אט סגור', '0:true:false:true:false:0:false:none:0', pg_temp.perms('free'));
  perform pg_temp.chk('מסלולים', 'בסיסי לא השתנה', '2990:true:false:true:true:5:false:none:0', pg_temp.perms('basic'));
  perform pg_temp.chk('מסלולים', 'פלוס לא השתנה', '4890:true:true:true:true:∞:true:none:0', pg_temp.perms('plus'));
  perform pg_temp.chk('מסלולים', 'VIP לא השתנה', '7990:true:true:true:true:∞:true:after_my_target:30', pg_temp.perms('vip'));
  r := pg_temp.as_user(uF, 'select (public.hdm_my_entitlements()->>''canTarget'') || '','' || (public.hdm_my_entitlements()->>''canChat'')');
  perform pg_temp.chk('חינם', 'hdm_my_entitlements: canTarget=true, canChat=false', 'ok:true,false', r);

  -- ---- חינם ↔ חינם ----
  perform pg_temp.chk('חינם↔חינם', 'חינם שולח 🎯 לחינם', 'ok:{"chat": null, "mutual": false, "targeted": true%', pg_temp.as_user(uF, format('select public.hdm_send_target(%L)::text', F2)));
  perform pg_temp.chk('חינם↔חינם', 'העניין נשמר', '1', (select count(*)::text from public.docs where collection = 'interests' and id = F || '__' || F2));
  r := pg_temp.as_user(uF2, format('select public.hdm_send_target(%L)::text', F));
  perform pg_temp.chk('חינם↔חינם', '🎯 חוזר: הדדי, בלי שיחה', 'ok:%"mutual": true%', r);
  perform pg_temp.chk('חינם↔חינם', 'השרת לא פתח שיחה (chat ≠ opened)', 'no', case when r like '%"chat": "opened"%' or r like '%"chat": "exists"%' then 'yes' else 'no' end);
  perform pg_temp.chk('חינם↔חינם', 'אין שיחה ואין התאמה במסד', '0', (select count(*)::text from public.docs where collection in ('chats','matches') and id = public.hdm_pair_id(F, F2)));

  -- ---- חינם → בתשלום (הבסיסי מסמן שני) ----
  perform pg_temp.chk('חינם↔בסיסי', 'חינם שולח 🎯 לבסיסי', 'ok:%"targeted": true%', pg_temp.as_user(uF, format('select public.hdm_send_target(%L)::text', B)));
  used_before := public.hdm_chats_used(B);
  r := pg_temp.as_user(uB, format('select public.hdm_send_target(%L)::text', F));
  perform pg_temp.chk('חינם↔בסיסי', 'בסיסי מסמן חזרה: הדדי, "הצד השני לא זמין"', 'ok:%"chat": "other_unavailable"%"mutual": true%', r);
  perform pg_temp.chk('חינם↔בסיסי', 'אין שיחה ואין התאמה במסד', '0', (select count(*)::text from public.docs where collection in ('chats','matches') and id = public.hdm_pair_id(F, B)));
  perform pg_temp.chk('חינם↔בסיסי', 'מכסת השיחות של הבסיסי לא נוצלה', used_before::text, public.hdm_chats_used(B)::text);

  -- ---- בתשלום → חינם (החינמי מסמן שני) ----
  perform pg_temp.chk('חינם↔פלוס', 'פלוס שולח 🎯 לחינם', 'ok:%"targeted": true%', pg_temp.as_user(uP, format('select public.hdm_send_target(%L)::text', F)));
  r := pg_temp.as_user(uF, format('select public.hdm_send_target(%L)::text', P));
  perform pg_temp.chk('חינם↔פלוס', 'חינם מסמן חזרה: הדדי, צריך מסלול', 'ok:%"chat": "hdm_plan_required"%"mutual": true%', r);
  perform pg_temp.chk('חינם↔פלוס', 'אין שיחה במסד', '0', (select count(*)::text from public.docs where collection in ('chats','matches') and id = public.hdm_pair_id(F, P)));
  perform pg_temp.chk('חינם↔פלוס', 'פלוס רואה שהחינמי סימן אותו', 'ok:%' || F || '%', pg_temp.as_user(uP, 'select public.hdm_who_targeted_me()::text'));
  perform pg_temp.chk('חינם↔VIP', 'חינם שולח 🎯 ל-VIP', 'ok:%"targeted": true%', pg_temp.as_user(uF, format('select public.hdm_send_target(%L)::text', V)));

  -- ---- עקיפה דרך קריאה ישירה לשרת / למסד ----
  perform pg_temp.chk('עקיפה', 'hdm_open_chat ישיר — נחסם', 'err:HDM_PLAN_REQUIRED%', pg_temp.as_user(uF, format('select public.hdm_open_chat(%L)', P)));
  perform pg_temp.chk('עקיפה', 'hdm_open_chat מצד הפלוס — נחסם', 'err:HDM_OTHER_UNAVAILABLE%', pg_temp.as_user(uP, format('select public.hdm_open_chat(%L)', F)));
  perform pg_temp.chk('עקיפה', 'יצירת שיחה ישירות במסד — נחסמת', 'err:%', pg_temp.as_user(uF, format($q$ insert into public.docs(collection,id,data) values ('chats', %L, '{"messages":[]}') returning id $q$, public.hdm_pair_id(F, P))));
  perform pg_temp.chk('עקיפה', 'יצירת התאמה ישירות במסד — נחסמת', 'err:%', pg_temp.as_user(uF, format($q$ insert into public.docs(collection,id,data) values ('matches', %L, '{}') returning id $q$, public.hdm_pair_id(F, P))));
  perform pg_temp.chk('עקיפה', 'חינם לא רואה מי סימן אותו', 'err:HDM_PLAN_REQUIRED%', pg_temp.as_user(uF, 'select public.hdm_who_targeted_me()::text'));
  perform pg_temp.chk('עקיפה', 'עדיין אין שום שיחה לחינמי', '0', (select count(*)::text from public.docs where collection = 'chats' and public.hdm_pair_has(id, F)));

  -- ---- שיחה קיימת: מנוי שפג (עכשיו חינם) לא קורא ולא שולח; השיחה נשמרת ----
  perform pg_temp.as_user(uX, format('select public.hdm_send_target(%L)::text', P));
  r := pg_temp.as_user(uP, format('select public.hdm_send_target(%L)::text', X));
  perform pg_temp.chk('שיחה קיימת', 'בסיסי↔פלוס: שיחה נפתחת כרגיל', 'ok:%"chat": "opened"%', r);
  perform pg_temp.chk('שיחה קיימת', 'הבסיסי שולח הודעה', 'ok:%', pg_temp.as_user(uX, format($q$ update public.docs set data = jsonb_set(data, '{messages}', jsonb_build_array(jsonb_build_object('senderId', %L, 'text', 'שלום', 'ts', 1))) where collection = 'chats' and id = %L returning id $q$, X, public.hdm_pair_id(X, P))));
  perform pg_temp.chk('שיחה קיימת', 'הבסיסי קורא את השיחה', 'ok:1', pg_temp.as_user(uX, format($q$ select count(*)::text from public.docs where collection = 'chats' and id = %L $q$, public.hdm_pair_id(X, P))));
  perform public.hdm_admin_expire(X);
  perform pg_temp.chk('שיחה קיימת', 'אחרי פקיעה — חינם', 'free', public.hdm_plan_of(X));
  perform pg_temp.chk('שיחה קיימת', 'חינם לא קורא הודעות', 'ok:0', pg_temp.as_user(uX, format($q$ select count(*)::text from public.docs where collection = 'chats' and id = %L $q$, public.hdm_pair_id(X, P))));
  perform pg_temp.chk('שיחה קיימת', 'חינם לא רואה שום שיחה ברשימה', 'ok:0', pg_temp.as_user(uX, $q$ select count(*)::text from public.docs where collection = 'chats' $q$));
  perform pg_temp.chk('שיחה קיימת', 'חינם לא שולח הודעה', 'ok:', pg_temp.as_user(uX, format($q$ update public.docs set data = jsonb_set(data, '{messages}', data->'messages' || jsonb_build_array(jsonb_build_object('senderId', %L, 'text', 'עוד', 'ts', 2))) where collection = 'chats' and id = %L returning id $q$, X, public.hdm_pair_id(X, P))));
  perform pg_temp.chk('שיחה קיימת', 'ההודעה הקיימת שמורה ולא השתנתה', '1|שלום', (select jsonb_array_length(data->'messages') || '|' || (data->'messages'->0->>'text') from public.docs where collection = 'chats' and id = public.hdm_pair_id(X, P)));
  perform pg_temp.chk('שיחה קיימת', 'הפלוס עדיין קורא את השיחה', 'ok:1', pg_temp.as_user(uP, format($q$ select count(*)::text from public.docs where collection = 'chats' and id = %L $q$, public.hdm_pair_id(X, P))));
  perform public.hdm_admin_set_plan(X, 'basic');
  perform pg_temp.chk('שיחה קיימת', 'אחרי שדרוג — קורא שוב את ההיסטוריה', 'ok:1', pg_temp.as_user(uX, format($q$ select jsonb_array_length(data->'messages')::text from public.docs where collection = 'chats' and id = %L $q$, public.hdm_pair_id(X, P))));

  -- ---- Plus ידני ומסלולים בתשלום — ללא שינוי ----
  perform pg_temp.chk('Plus ידני', 'נשאר פלוס', 'plus', public.hdm_plan_of(M));
  perform pg_temp.chk('Plus ידני', 'ללא תפוגה, ללא חיוב, ללא חידוש', 'manual|true|false', (select source || '|' || (current_period_end is null)::text || '|' || coalesce(auto_renew::text, 'false') from public.hdm_subscriptions where profile_id = M));
  perform pg_temp.chk('Plus ידני', '🎯 עובד', 'ok:%"targeted": true%', pg_temp.as_user(uM, format('select public.hdm_send_target(%L)::text', V)));
  r := pg_temp.as_user(uV, format('select public.hdm_send_target(%L)::text', M));
  perform pg_temp.chk('Plus ידני', '🎯 הדדי עם VIP פותח שיחה כרגיל', 'ok:%"chat": "opened"%', r);
  perform pg_temp.chk('Plus ידני', 'קורא את השיחה', 'ok:1', pg_temp.as_user(uM, format($q$ select count(*)::text from public.docs where collection = 'chats' and id = %L $q$, public.hdm_pair_id(M, V))));
  perform pg_temp.chk('מנויים', 'מנויי בסיסי/פלוס/VIP/ידני לא השתנו', subs_before, (select md5(string_agg(to_jsonb(s)::text, ',' order by profile_id)) from public.hdm_subscriptions s where profile_id in (B, P, V, M)));
end $$;
select n, area as "תחום", name as "בדיקה", exp as "צפוי", got as "התקבל", case when ok then '✅' else '❌' end as "עבר" from t_res order by n;
select 'סיכום: עברו ' || count(*) filter (where ok) || ' מתוך ' || count(*) as "סיכום" from t_res;
rollback;
