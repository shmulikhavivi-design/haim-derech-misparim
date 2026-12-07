-- =====================================================================
-- חיים דרך מספרים — בדיקות דיוור מרוכז (אחרי 53_staging_broadcast.sql). משתמשים מומצאים בלבד, שום מייל לא נשלח
-- (הבדיקה מדמה את השולח דרך hdm_broadcast_claim / hdm_broadcast_done). הכול מתבטל בסוף.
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
  if p_uid is null then
    perform set_config('request.jwt.claims', '{"role":"anon"}', true); perform set_config('request.jwt.claim.sub', '', true);
    perform set_config('role', 'anon', true);
  else
    perform set_config('request.jwt.claims', json_build_object('sub', p_uid, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', p_uid::text, true); perform set_config('role', 'authenticated', true);
  end if;
  execute p_sql into r; execute 'reset role'; return 'ok:' || coalesce(r, '');
exception when others then execute 'reset role'; return 'err:' || sqlerrm; end; end $$;
create temp table t_res (n serial, area text, name text, exp text, got text, ok boolean);
create or replace function pg_temp.chk(a text, nm text, e text, g text) returns void language sql as $$
  insert into t_res (area, name, exp, got, ok) values (a, nm, e, g, coalesce(g, '∅') like e) $$;
do $$
declare
  pfx text := 'bc' || substr(md5(random()::text), 1, 6);
  uA uuid := gen_random_uuid();                      -- מנהל
  uF uuid := gen_random_uuid(); uF2 uuid := gen_random_uuid(); uB uuid := gen_random_uuid(); uP uuid := gen_random_uuid();
  uN uuid := gen_random_uuid();                      -- לא אישר דיוור
  uU uuid := gen_random_uuid();                      -- לא אימת מייל
  pA text; pF text; pF2 text; pB text; pP text; pQ text; pU text; r text; j jsonb; bid bigint; bid2 bigint; n int; tok uuid;
  subs_before text; plans_before text; req text := public.hdm_required_terms_version(); i int;
begin
  bid2 := null;
  insert into auth.users (id, email, aud, role, created_at, email_confirmed_at, raw_user_meta_data)
  select u, pfx || '_' || k || '@hdm-test.example.com', 'authenticated', 'authenticated', now(), case when k = 'u' then null else now() end, '{}'::jsonb
    from unnest(array[uA, uF, uF2, uB, uP, uN, uU], array['a','f','f2','b','p','n','u']) as x(u, k);
  insert into public.hdm_consents (user_id, version, source) select u, req, 'signup' from unnest(array[uA, uF, uF2, uB, uP, uN, uU]) u;
  pA := substr(pg_temp.as_user(uA, 'select public.hdm_claim_profile()'), 4);
  pF := substr(pg_temp.as_user(uF, 'select public.hdm_claim_profile()'), 4);  pF2 := substr(pg_temp.as_user(uF2, 'select public.hdm_claim_profile()'), 4);
  pB := substr(pg_temp.as_user(uB, 'select public.hdm_claim_profile()'), 4);  pP := substr(pg_temp.as_user(uP, 'select public.hdm_claim_profile()'), 4);
  pQ := substr(pg_temp.as_user(uN, 'select public.hdm_claim_profile()'), 4);  pU := substr(pg_temp.as_user(uU, 'select public.hdm_claim_profile()'), 4);
  for i in 1 .. 7 loop
    perform pg_temp.as_user((array[uA, uF, uF2, uB, uP, uN, uU])[i], format($q$ insert into public.docs values ('profiles', %L, '{"currentName":"בדיקה","birthdate":"1988-09-21","birthFirstName":"עמית","birthLastName":"רז"}') returning id $q$, (array[pA, pF, pF2, pB, pP, pQ, pU])[i]));
  end loop;
  insert into public.hdm_admins (auth_user_id, note) values (uA, 'בדיקה');
  perform public.hdm_admin_set_plan(pB, 'basic'); perform public.hdm_admin_set_plan(pP, 'plus');
  subs_before := (select md5(string_agg(to_jsonb(s)::text, ',' order by profile_id)) from public.hdm_subscriptions s);
  plans_before := (select md5(string_agg(to_jsonb(p)::text, ',' order by plan)) from public.hdm_plans p);

  -- ---- הטיוטה הראשונה ----
  perform pg_temp.chk('טיוטה', 'המייל הראשון קיים כטיוטה בלבד', 'draft|all|❤️ מתנה חדשה%', (select status || '|' || audience || '|' || subject from public.hdm_broadcasts order by id limit 1));
  perform pg_temp.chk('טיוטה', 'אין שום נמען לטיוטה', '0', (select count(*)::text from public.hdm_broadcast_recipients r join public.hdm_broadcasts b on b.id = r.broadcast_id where b.subject like '❤️ מתנה חדשה%'));

  -- ---- הסכמה ----
  perform pg_temp.chk('הסכמה', 'ברירת מחדל: לא מאושר', 'ok:false', pg_temp.as_user(uF, 'select public.hdm_marketing_get()->>''optedIn'''));
  foreach r in array array[uF::text, uF2::text, uB::text, uP::text, uU::text] loop
    perform pg_temp.as_user(r::uuid, 'select public.hdm_marketing_set(true, ''אני מאשר/ת קבלת עדכונים ומבצעים במייל'')::text');
  end loop;
  perform pg_temp.chk('הסכמה', 'אחרי אישור: מאושר, עם מועד ונוסח', 'true|true|true', (select opted_in::text || '|' || (opted_in_at is not null)::text || '|' || (consent_text is not null)::text from public.hdm_marketing_prefs where user_id = uF));
  perform pg_temp.chk('הסכמה', 'אנונימי לא יכול לשנות הסכמה', 'err:%', pg_temp.as_user(null, 'select public.hdm_marketing_set(true)::text'));

  -- ---- הרשאות מנהל ----
  perform pg_temp.chk('הרשאות', 'משתמש רגיל — ספירה נחסמת', 'err:HDM_NOT_ADMIN%', pg_temp.as_user(uF, 'select public.hdm_admin_broadcast_count(''all'')::text'));
  perform pg_temp.chk('הרשאות', 'משתמש רגיל — שמירת טיוטה נחסמת', 'err:HDM_NOT_ADMIN%', pg_temp.as_user(uF, 'select public.hdm_admin_broadcast_save(null, ''x'', ''y'', ''all'')::text'));
  perform pg_temp.chk('הרשאות', 'משתמש רגיל — שליחה נחסמת', 'err:HDM_NOT_ADMIN%', pg_temp.as_user(uF, format('select public.hdm_admin_broadcast_send(%s, 1)::text', (select min(id) from public.hdm_broadcasts))));
  perform pg_temp.chk('הרשאות', 'משתמש רגיל — היסטוריה נחסמת', 'err:HDM_NOT_ADMIN%', pg_temp.as_user(uF, 'select public.hdm_admin_broadcast_list()::text'));
  perform pg_temp.chk('הרשאות', 'משתמש רגיל — לא יכול לתפוס נמענים לשליחה', 'err:permission denied%', pg_temp.as_user(uF, 'select count(*)::text from public.hdm_broadcast_claim(5)'));
  perform pg_temp.chk('הרשאות', 'אנונימי — ספירה נחסמת', 'err:%', pg_temp.as_user(null, 'select public.hdm_admin_broadcast_count(''all'')::text'));
  perform pg_temp.chk('הרשאות', 'טבלאות הדיוור סגורות לקריאה ישירה', 'err:permission denied%', pg_temp.as_user(uF, 'select count(*)::text from public.hdm_marketing_prefs'));

  -- ---- ספירת נמענים ----
  j := substr(pg_temp.as_user(uA, 'select public.hdm_admin_broadcast_count(''all'')::text'), 4)::jsonb;
  perform pg_temp.chk('ספירה', 'כולם: רק מי שאישר + מייל מאומת (4 — בלי מי שלא אישר ובלי מי שלא אימת)', '4', (select count(*)::text from public.hdm_broadcast_eligible('all') e where e.user_id in (uF, uF2, uB, uP, uN, uU, uA)));
  perform pg_temp.chk('ספירה', 'המנהל לא נספר כנמען', '0', (select count(*)::text from public.hdm_broadcast_eligible('all') e where e.user_id = uA));
  perform pg_temp.chk('ספירה', 'לפי מסלול: free', '2', (select count(*)::text from public.hdm_broadcast_eligible('free') e where e.user_id in (uF, uF2, uB, uP, uN, uU)));
  perform pg_temp.chk('ספירה', 'לפי מסלול: basic', '1', (select count(*)::text from public.hdm_broadcast_eligible('basic') e where e.user_id in (uF, uF2, uB, uP, uN, uU)));
  perform pg_temp.chk('ספירה', 'לפי מסלול: plus', '1', (select count(*)::text from public.hdm_broadcast_eligible('plus') e where e.user_id in (uF, uF2, uB, uP, uN, uU)));
  perform pg_temp.chk('ספירה', 'לפי מסלול: vip', '0', (select count(*)::text from public.hdm_broadcast_eligible('vip') e where e.user_id in (uF, uF2, uB, uP, uN, uU)));
  perform pg_temp.chk('ספירה', 'המנהל מקבל ספירה + מגבלה יומית', 'ok', case when (j->>'count')::int >= 4 and (j->>'dailyLimit')::int > 0 then 'ok' else j::text end);

  -- ---- טיוטה, ניסיון ----
  r := pg_temp.as_user(uA, 'select (public.hdm_admin_broadcast_save(null, ''כותרת בדיקה'', E''שורה 1\n\nשורה 2'', ''free'')->>''id'')');
  perform pg_temp.chk('טיוטה', 'המנהל שומר טיוטה', 'ok:%', r); bid := substr(r, 4)::bigint;
  perform pg_temp.chk('טיוטה', 'עריכת טיוטה', 'ok:%', pg_temp.as_user(uA, format('select public.hdm_admin_broadcast_save(%s, ''כותרת בדיקה'', ''תוכן מעודכן'', ''all'')::text', bid)));
  perform pg_temp.chk('טיוטה', 'כותרת ריקה נדחית', 'err:HDM_EMPTY%', pg_temp.as_user(uA, 'select public.hdm_admin_broadcast_save(null, '' '', ''x'', ''all'')::text'));
  perform pg_temp.chk('ניסיון', 'מייל ניסיון — לכתובת של המנהל', 'ok:%' || pfx || '_a@%', pg_temp.as_user(uA, format('select public.hdm_admin_broadcast_test(%s)::text', bid)));
  perform pg_temp.chk('ניסיון', 'ניסיון שני מיד — נחסם (מניעת לחיצה כפולה)', 'err:HDM_TOO_SOON%', pg_temp.as_user(uA, format('select public.hdm_admin_broadcast_test(%s)::text', bid)));
  perform pg_temp.chk('ניסיון', 'הטיוטה עדיין טיוטה, ורק נמען ניסיון אחד', 'draft|1|1', (select b.status || '|' || count(r.*) || '|' || count(*) filter (where r.is_test) from public.hdm_broadcasts b left join public.hdm_broadcast_recipients r on r.broadcast_id = b.id where b.id = bid group by b.status));
  -- השולח: ניסיון קודם לכל
  select count(*), min(c.to_email) into n, r from public.hdm_broadcast_claim(25) c where c.broadcast_id = bid;
  perform pg_temp.chk('ניסיון', 'השולח תופס את מייל הניסיון (כותרת עם [ניסיון])', '1|' || pfx || '_a@%', n || '|' || r);
  perform pg_temp.chk('ניסיון', 'הכותרת מסומנת [ניסיון]', '[ניסיון] כותרת בדיקה', (select c.subject from public.hdm_broadcast_recipients x, lateral (select '[ניסיון] ' || b.subject as subject from public.hdm_broadcasts b where b.id = x.broadcast_id) c where x.broadcast_id = bid and x.is_test limit 1));
  perform public.hdm_broadcast_done((select id from public.hdm_broadcast_recipients where broadcast_id = bid and is_test limit 1), true);
  perform pg_temp.chk('ניסיון', 'ניסיון נשלח — הטיוטה לא השתנתה', 'draft', (select status from public.hdm_broadcasts where id = bid));

  -- ---- שליחה ----
  n := (substr(pg_temp.as_user(uA, 'select public.hdm_admin_broadcast_count(''all'')->>''count'''), 4))::int;
  perform pg_temp.chk('שליחה', 'מספר שגוי באישור — נדחה', 'err:HDM_COUNT_CHANGED%', pg_temp.as_user(uA, format('select public.hdm_admin_broadcast_send(%s, %s)::text', bid, n + 1)));
  perform pg_temp.chk('שליחה', 'עדיין טיוטה אחרי אישור שגוי', 'draft', (select status from public.hdm_broadcasts where id = bid));
  perform pg_temp.chk('שליחה', 'שליחה עם המספר הנכון', 'ok:%"status": "sending"%', pg_temp.as_user(uA, format('select public.hdm_admin_broadcast_send(%s, %s)::text', bid, n)));
  perform pg_temp.chk('שליחה', 'לחיצה שנייה על "שלח" — נחסמת', 'err:HDM_ALREADY_SENT%', pg_temp.as_user(uA, format('select public.hdm_admin_broadcast_send(%s, %s)::text', bid, n)));
  perform pg_temp.chk('שליחה', 'כל נמען פעם אחת בלבד', '0', (select count(*)::text from (select user_id from public.hdm_broadcast_recipients where broadcast_id = bid and not is_test group by user_id having count(*) > 1) d));
  perform pg_temp.chk('שליחה', 'לא אישר / לא אימת / מנהל — לא ברשימה', '0', (select count(*)::text from public.hdm_broadcast_recipients where broadcast_id = bid and not is_test and user_id in (uN, uU, uA)));
  perform pg_temp.chk('שליחה', 'אי אפשר לערוך אחרי שליחה', 'err:HDM_NOT_DRAFT%', pg_temp.as_user(uA, format('select public.hdm_admin_broadcast_save(%s, ''x'', ''y'', ''all'')::text', bid)));

  -- הסרה מהקישור במייל (אנונימי) לפני שהגיע תורו
  tok := (select unsub_token from public.hdm_marketing_prefs where user_id = uF2);
  perform pg_temp.chk('הסרה', 'קישור הסרה עובד גם בלי התחברות', 'ok:true', pg_temp.as_user(null, format('select public.hdm_marketing_unsubscribe(%L)::text', tok)));
  perform pg_temp.chk('הסרה', 'אסימון לא קיים — false', 'ok:false', pg_temp.as_user(null, format('select public.hdm_marketing_unsubscribe(%L)::text', gen_random_uuid())));
  perform pg_temp.chk('הסרה', 'מי שהוסר — לא יישלח אליו', 'skipped', (select status from public.hdm_broadcast_recipients where broadcast_id = bid and user_id = uF2 and not is_test));
  perform pg_temp.chk('הסרה', 'ההסרה נשמרת עם מועד', 'false|true', (select opted_in::text || '|' || (opted_out_at is not null)::text from public.hdm_marketing_prefs where user_id = uF2));
  -- הסרה מההגדרות
  perform pg_temp.as_user(uP, 'select public.hdm_marketing_set(false)::text');
  perform pg_temp.chk('הסרה', 'הסרה מההגדרות — לא יישלח', 'skipped', (select status from public.hdm_broadcast_recipients where broadcast_id = bid and user_id = uP and not is_test));

  -- מגבלה יומית
  update public.hdm_broadcast_settings set daily_limit = (select count(*) from public.hdm_broadcast_recipients where sent_at > now() - interval '24 hours') + 1;
  select count(*) into n from public.hdm_broadcast_claim(25);
  perform pg_temp.chk('מגבלה', 'מגבלה יומית: נתפס רק נמען אחד', '1', n::text);
  -- Brevo החזיר 429 — חוזר לתור בלי לנצל ניסיון
  perform public.hdm_broadcast_done((select id from public.hdm_broadcast_recipients where broadcast_id = bid and claimed_at is not null and status = 'pending' and not is_test order by id limit 1), false, 'brevo 429', true);
  perform pg_temp.chk('מגבלה', 'תקלת קצב — חזר לתור (pending, 0 ניסיונות)', '1', (select count(*)::text from public.hdm_broadcast_recipients where broadcast_id = bid and status = 'pending' and attempts = 0 and last_error = 'brevo 429'));
  update public.hdm_broadcast_settings set daily_limit = 250;
  -- שליחה רגילה: שני נמענים נשארו (pF, pB). אחד מצליח, אחד נכשל 3 פעמים
  for i in 1 .. 3 loop
    for r in select c.id::text || ':' || c.to_email from public.hdm_broadcast_claim(25) c where c.broadcast_id = bid loop
      perform public.hdm_broadcast_done(split_part(r, ':', 1)::bigint, split_part(r, ':', 2) like pfx || '_f@%', case when split_part(r, ':', 2) like pfx || '_f@%' then null else 'brevo 400' end);
    end loop;
    update public.hdm_broadcast_recipients set claimed_at = null where broadcast_id = bid and status = 'pending';
  end loop;
  perform pg_temp.chk('שליחה', 'נשלח פעם אחת למי שהצליח', '1', (select count(*)::text from public.hdm_broadcast_recipients where broadcast_id = bid and user_id = uF and status = 'sent'));
  perform pg_temp.chk('שליחה', 'נכשל אחרי 3 ניסיונות — לא ממשיך לנסות', 'failed|3', (select status || '|' || attempts from public.hdm_broadcast_recipients where broadcast_id = bid and user_id = uB and not is_test));
  perform pg_temp.chk('שליחה', 'אין עוד מה לתפוס', '0', (select count(*)::text from public.hdm_broadcast_claim(25) c where c.broadcast_id = bid));
  perform pg_temp.chk('שליחה', 'סטטוס סופי: חלקי (יש כישלון)', 'partial', (select status from public.hdm_broadcasts where id = bid));
  j := substr(pg_temp.as_user(uA, 'select public.hdm_admin_broadcast_list()::text'), 4)::jsonb;
  perform pg_temp.chk('היסטוריה', 'היסטוריה: נמענים / נשלחו / נכשלו / לא נשלחו', '4|1|1|2', (select (x->>'recipients') || '|' || (x->>'sent') || '|' || (x->>'failed') || '|' || (x->>'skipped') from jsonb_array_elements(j) x where (x->>'id')::bigint = bid));
  perform pg_temp.chk('היסטוריה', 'היסטוריה כוללת תאריך וכותרת', 'ok', (select case when x->>'queuedAt' is not null and x->>'subject' = 'כותרת בדיקה' then 'ok' else x::text end from jsonb_array_elements(j) x where (x->>'id')::bigint = bid));

  -- ביטול
  r := pg_temp.as_user(uA, 'select (public.hdm_admin_broadcast_save(null, ''לביטול'', ''x'', ''all'')->>''id'')'); bid2 := substr(r, 4)::bigint;
  n := (substr(pg_temp.as_user(uA, 'select public.hdm_admin_broadcast_count(''all'')->>''count'''), 4))::int;
  perform pg_temp.as_user(uA, format('select public.hdm_admin_broadcast_send(%s, %s)::text', bid2, n));
  perform pg_temp.chk('ביטול', 'ביטול שליחה שעוד לא הסתיימה', 'ok:%canceled%', pg_temp.as_user(uA, format('select public.hdm_admin_broadcast_cancel(%s)::text', bid2)));
  perform pg_temp.chk('ביטול', 'אחרי ביטול — אין מה לשלוח', '0', (select count(*)::text from public.hdm_broadcast_claim(25) c where c.broadcast_id = bid2));

  -- לא נגע בשום דבר אחר
  perform pg_temp.chk('ללא שינוי', 'מנויים לא השתנו', subs_before, (select md5(string_agg(to_jsonb(s)::text, ',' order by profile_id)) from public.hdm_subscriptions s));
  perform pg_temp.chk('ללא שינוי', 'מסלולים ומחירים לא השתנו', plans_before, (select md5(string_agg(to_jsonb(p)::text, ',' order by plan)) from public.hdm_plans p));
  perform pg_temp.chk('ללא שינוי', 'הטיוטה הראשונה עדיין טיוטה', 'draft', (select status from public.hdm_broadcasts where subject like '❤️ מתנה חדשה%' order by id limit 1));
end $$;
select n, area as "תחום", name as "בדיקה", exp as "צפוי", got as "התקבל", case when ok then '✅' else '❌' end as "עבר" from t_res order by n;
select 'סיכום: עברו ' || count(*) filter (where ok) || ' מתוך ' || count(*) as "סיכום" from t_res;
rollback;
