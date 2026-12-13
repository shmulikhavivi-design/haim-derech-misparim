-- =====================================================================
-- חיים דרך מספרים — בדיקות דיוור מרוכז, הודעות שיווקיות (אחרי 53_staging_broadcast.sql + 55_staging_broadcast_kinds.sql). משתמשים מומצאים בלבד, שום מייל לא נשלח
-- (הבדיקה מדמה את השולח דרך hdm_broadcast_claim_v3 / hdm_broadcast_done). הכול מתבטל בסוף.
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
  pA text; pF text; pF2 text; pB text; pP text; pQ text; pU text; r text; j jsonb; bid bigint; bid2 bigint; bid3 bigint; bid4 bigint; bid5 bigint; x bigint; n int; tok uuid;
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
  perform pg_temp.chk('טיוטה', 'הטיוטה על הלייקים — הודעת שירות, טיוטה בלבד', 'draft|all|service|🎯 עדכון%', (select status || '|' || audience || '|' || kind || '|' || subject from public.hdm_broadcasts order by id limit 1));
  perform pg_temp.chk('טיוטה', 'בלי עידוד לרכישת מנוי', '0', (select count(*)::text from public.hdm_broadcasts where id = (select min(id) from public.hdm_broadcasts) and (body_text like '%מנוי%' or body_text like '%הצטרפו%' or body_text like '%שדרג%')));
  perform pg_temp.chk('טיוטה', 'אין שום נמען לטיוטה', '0', (select count(*)::text from public.hdm_broadcast_recipients r where r.broadcast_id = (select min(id) from public.hdm_broadcasts)));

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
  perform pg_temp.chk('הרשאות', 'משתמש רגיל — לא יכול לתפוס נמענים לשליחה', 'err:permission denied%', pg_temp.as_user(uF, 'select count(*)::text from public.hdm_broadcast_claim_v3(5)'));
  perform pg_temp.chk('הרשאות', 'אנונימי — ספירה נחסמת', 'err:%', pg_temp.as_user(null, 'select public.hdm_admin_broadcast_count(''all'')::text'));
  perform pg_temp.chk('הרשאות', 'טבלאות הדיוור סגורות לקריאה ישירה', 'err:permission denied%', pg_temp.as_user(uF, 'select count(*)::text from public.hdm_marketing_prefs'));

  -- ---- ספירת נמענים ----
  j := substr(pg_temp.as_user(uA, 'select public.hdm_admin_broadcast_count(''all'')::text'), 4)::jsonb;
  perform pg_temp.chk('ספירה', 'כולם: רק מי שאישר + מייל מאומת (4 — בלי מי שלא אישר ובלי מי שלא אימת)', '4', (select count(*)::text from public.hdm_broadcast_eligible('all', 'marketing') e where e.user_id in (uF, uF2, uB, uP, uN, uU, uA)));
  perform pg_temp.chk('ספירה', 'המנהל לא נספר כנמען', '0', (select count(*)::text from public.hdm_broadcast_eligible('all', 'marketing') e where e.user_id = uA));
  perform pg_temp.chk('ספירה', 'לפי מסלול: free', '2', (select count(*)::text from public.hdm_broadcast_eligible('free', 'marketing') e where e.user_id in (uF, uF2, uB, uP, uN, uU)));
  perform pg_temp.chk('ספירה', 'לפי מסלול: basic', '1', (select count(*)::text from public.hdm_broadcast_eligible('basic', 'marketing') e where e.user_id in (uF, uF2, uB, uP, uN, uU)));
  perform pg_temp.chk('ספירה', 'לפי מסלול: plus', '1', (select count(*)::text from public.hdm_broadcast_eligible('plus', 'marketing') e where e.user_id in (uF, uF2, uB, uP, uN, uU)));
  perform pg_temp.chk('ספירה', 'לפי מסלול: vip', '0', (select count(*)::text from public.hdm_broadcast_eligible('vip', 'marketing') e where e.user_id in (uF, uF2, uB, uP, uN, uU)));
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
  select count(*), min(c.to_email) into n, r from public.hdm_broadcast_claim_v3(25) c where c.broadcast_id = bid;
  perform pg_temp.chk('ניסיון', 'השולח תופס את מייל הניסיון (כותרת עם [ניסיון])', '1|' || pfx || '_a@%', n || '|' || r);
  perform pg_temp.chk('ניסיון', 'הכותרת מסומנת [ניסיון]', '[ניסיון] כותרת בדיקה', (select c.subject from public.hdm_broadcast_recipients x, lateral (select '[ניסיון] ' || b.subject as subject from public.hdm_broadcasts b where b.id = x.broadcast_id) c where x.broadcast_id = bid and x.is_test limit 1));
  perform pg_temp.chk('ניסיון', 'לפני השליחה: begin מאשר (pending → sending)', 'true', public.hdm_broadcast_begin((select id from public.hdm_broadcast_recipients where broadcast_id = bid and is_test limit 1))::text);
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
  update public.hdm_broadcast_settings set daily_limit = (select count(*) from public.hdm_broadcast_recipients
    where sent_at > now() - interval '24 hours' or (status in ('sending', 'failed') and claimed_at > now() - interval '24 hours')) + 1;
  select count(*), min(c.id) into n, x from public.hdm_broadcast_claim_v3(25) c;
  perform pg_temp.chk('מגבלה', 'מגבלה יומית: נתפס רק נמען אחד', '1', n::text);
  -- Brevo החזיר 429 (לא התקבל) — חוזר לתור
  perform pg_temp.chk('כפילות', 'begin ראשון — מאשר שליחה', 'true', public.hdm_broadcast_begin(x)::text);
  perform pg_temp.chk('כפילות', 'begin שני לאותו נמען (שליחה מקבילה) — נדחה', 'false', public.hdm_broadcast_begin(x)::text);
  perform public.hdm_broadcast_done(x, false, 'brevo 429', true);
  perform pg_temp.chk('מגבלה', '429 — חזר לתור (pending, לא נתפס)', 'pending|true|brevo 429', (select status || '|' || (claimed_at is null)::text || '|' || last_error from public.hdm_broadcast_recipients where id = x));
  update public.hdm_broadcast_settings set daily_limit = 250;
  -- שליחה רגילה: שני נמענים נשארו (pF, pB). אחד מצליח, אחד נדחה ע"י Brevo (400) — סופי, בלי ניסיון חוזר
  for r in select c.id::text || ':' || c.to_email from public.hdm_broadcast_claim_v3(25) c where c.broadcast_id = bid loop
    if public.hdm_broadcast_begin(split_part(r, ':', 1)::bigint) then
      perform public.hdm_broadcast_done(split_part(r, ':', 1)::bigint, split_part(r, ':', 2) like pfx || '_f@%', case when split_part(r, ':', 2) like pfx || '_f@%' then null else 'brevo 400' end);
    end if;
  end loop;
  perform pg_temp.chk('שליחה', 'נשלח פעם אחת למי שהצליח', '1', (select count(*)::text from public.hdm_broadcast_recipients where broadcast_id = bid and user_id = uF and status = 'sent'));
  perform pg_temp.chk('שליחה', 'נדחה ע"י Brevo — סופי אחרי ניסיון אחד', 'failed|1', (select status || '|' || attempts from public.hdm_broadcast_recipients where broadcast_id = bid and user_id = uB and not is_test));
  perform pg_temp.chk('שליחה', 'אין עוד מה לתפוס', '0', (select count(*)::text from public.hdm_broadcast_claim_v3(25) c where c.broadcast_id = bid));
  perform pg_temp.chk('שליחה', 'סטטוס סופי: חלקי (יש כישלון)', 'partial', (select status from public.hdm_broadcasts where id = bid));
  j := substr(pg_temp.as_user(uA, 'select public.hdm_admin_broadcast_list()::text'), 4)::jsonb;
  perform pg_temp.chk('היסטוריה', 'היסטוריה: נמענים / נשלחו / נכשלו / לא נשלחו', '4|1|1|2', (select (x2->>'recipients') || '|' || (x2->>'sent') || '|' || (x2->>'failed') || '|' || (x2->>'skipped') from jsonb_array_elements(j) x2 where (x2->>'id')::bigint = bid));
  perform pg_temp.chk('היסטוריה', 'היסטוריה כוללת תאריך וכותרת', 'ok', (select case when x2->>'queuedAt' is not null and x2->>'subject' = 'כותרת בדיקה' then 'ok' else x2::text end from jsonb_array_elements(j) x2 where (x2->>'id')::bigint = bid));

  -- כפילות בתקלת תקשורת: מייל שיצא ל-Brevo בלי תוצאה ידועה — לא נשלח שוב לעולם
  r := pg_temp.as_user(uA, 'select (public.hdm_admin_broadcast_save(null, ''תקשורת'', ''x'', ''all'')->>''id'')'); bid3 := substr(r, 4)::bigint;
  n := (substr(pg_temp.as_user(uA, 'select public.hdm_admin_broadcast_count(''all'')->>''count'''), 4))::int;
  perform pg_temp.as_user(uA, format('select public.hdm_admin_broadcast_send(%s, %s)::text', bid3, n));
  perform public.hdm_broadcast_claim_v3(25);
  x := (select id from public.hdm_broadcast_recipients where broadcast_id = bid3 and user_id = uF);
  perform public.hdm_broadcast_begin(x);                                              -- נשלח ל-Brevo… והשולח קרס לפני שסימן תוצאה
  update public.hdm_broadcast_recipients set claimed_at = now() - interval '20 minutes' where id = x;
  perform pg_temp.chk('כפילות', 'קריסה אחרי שליחה: לא נתפס שוב', '0', (select count(*)::text from public.hdm_broadcast_claim_v3(25) c where c.id = x));
  perform pg_temp.chk('כפילות', 'קריסה אחרי שליחה: סומן failed (לא נשלח שוב)', 'failed|no_result%', (select status || '|' || last_error from public.hdm_broadcast_recipients where id = x));
  perform pg_temp.chk('כפילות', 'begin על מי שכבר יצא — נדחה', 'false', public.hdm_broadcast_begin(x)::text);
  x := (select id from public.hdm_broadcast_recipients where broadcast_id = bid3 and user_id = uB);
  update public.hdm_broadcast_recipients set claimed_at = now() where id = x;
  perform public.hdm_broadcast_begin(x);
  perform public.hdm_broadcast_done(x, false, 'network (unknown if delivered; not resent): timeout', false);   -- תקלת תקשורת
  perform pg_temp.chk('כפילות', 'תקלת תקשורת: סופי, לא חוזר לתור', 'failed', (select status from public.hdm_broadcast_recipients where id = x));
  perform pg_temp.chk('כפילות', 'תקלת תקשורת: אין מה לתפוס שוב', '0', (select count(*)::text from public.hdm_broadcast_claim_v3(25) c where c.broadcast_id = bid3));
  perform pg_temp.chk('כפילות', 'done חוזר על מי שכבר הסתיים — לא משנה', 'failed', (select status from public.hdm_broadcast_recipients where id = x));
  perform public.hdm_broadcast_done(x, true);
  perform pg_temp.chk('כפילות', 'אחרי done כפול — עדיין failed (לא "נשלח" פעמיים)', 'failed', (select status from public.hdm_broadcast_recipients where id = x));

  -- ביטול אחרי שהשולח כבר תפס נמענים: לא יוצא אף מייל
  r := pg_temp.as_user(uA, 'select (public.hdm_admin_broadcast_save(null, ''לביטול'', ''x'', ''all'')->>''id'')'); bid2 := substr(r, 4)::bigint;
  n := (substr(pg_temp.as_user(uA, 'select public.hdm_admin_broadcast_count(''all'')->>''count'''), 4))::int;
  perform pg_temp.as_user(uA, format('select public.hdm_admin_broadcast_send(%s, %s)::text', bid2, n));
  perform pg_temp.chk('ביטול', 'השולח תפס נמענים', '2', (select count(*)::text from public.hdm_broadcast_claim_v3(25) c where c.broadcast_id = bid2));
  perform pg_temp.chk('ביטול', 'ביטול שליחה שעוד לא הסתיימה', 'ok:%canceled%', pg_temp.as_user(uA, format('select public.hdm_admin_broadcast_cancel(%s)::text', bid2)));
  perform pg_temp.chk('ביטול', 'אחרי ביטול — begin נדחה לכל הנמענים שנתפסו', '0', (select count(*)::text from public.hdm_broadcast_recipients r2 where r2.broadcast_id = bid2 and public.hdm_broadcast_begin(r2.id)));
  perform pg_temp.chk('ביטול', 'אף נמען לא במצב שליחה / נשלח', '0', (select count(*)::text from public.hdm_broadcast_recipients where broadcast_id = bid2 and status in ('sending', 'sent')));
  perform pg_temp.chk('ביטול', 'אחרי ביטול — אין מה לשלוח', '0', (select count(*)::text from public.hdm_broadcast_claim_v3(25) c where c.broadcast_id = bid2));
  -- ביטול שקרה בדיוק בין התפיסה לשליחה (השליחה בוטלה, הנמען עוד pending)
  r := pg_temp.as_user(uA, 'select (public.hdm_admin_broadcast_save(null, ''מרוץ'', ''x'', ''all'')->>''id'')'); bid4 := substr(r, 4)::bigint;
  n := (substr(pg_temp.as_user(uA, 'select public.hdm_admin_broadcast_count(''all'')->>''count'''), 4))::int;
  perform pg_temp.as_user(uA, format('select public.hdm_admin_broadcast_send(%s, %s)::text', bid4, n));
  perform public.hdm_broadcast_claim_v3(25);
  update public.hdm_broadcasts set status = 'canceled' where id = bid4;
  x := (select id from public.hdm_broadcast_recipients where broadcast_id = bid4 and user_id = uF);
  perform pg_temp.chk('ביטול', 'מרוץ ביטול: begin נדחה', 'false', public.hdm_broadcast_begin(x)::text);
  perform pg_temp.chk('ביטול', 'מרוץ ביטול: הנמען מסומן "בוטל" ולא נשלח', 'skipped|canceled', (select status || '|' || last_error from public.hdm_broadcast_recipients where id = x));

  -- עצירת חירום
  update public.hdm_broadcast_settings set paused = true;
  r := pg_temp.as_user(uA, 'select (public.hdm_admin_broadcast_save(null, ''עצירה'', ''x'', ''all'')->>''id'')'); bid5 := substr(r, 4)::bigint;
  n := (substr(pg_temp.as_user(uA, 'select public.hdm_admin_broadcast_count(''all'')->>''count'''), 4))::int;
  perform pg_temp.as_user(uA, format('select public.hdm_admin_broadcast_send(%s, %s)::text', bid5, n));
  perform pg_temp.chk('עצירה', 'עצירת חירום: השולח לא תופס כלום', '0', (select count(*)::text from public.hdm_broadcast_claim_v3(25) c where c.broadcast_id = bid5));
  x := (select id from public.hdm_broadcast_recipients where broadcast_id = bid5 and user_id = uF);
  perform pg_temp.chk('עצירה', 'עצירת חירום: begin נדחה', 'false', public.hdm_broadcast_begin(x)::text);
  perform pg_temp.chk('עצירה', 'עצירת חירום: הנמען נשאר בתור (לא נשלח, לא בוטל)', 'pending', (select status from public.hdm_broadcast_recipients where id = x));
  update public.hdm_broadcast_settings set paused = false;

  -- הסרה אחרי שהשולח כבר תפס את הנמען
  perform public.hdm_broadcast_claim_v3(25);
  perform pg_temp.as_user(uF, 'select public.hdm_marketing_set(false)::text');
  perform pg_temp.chk('הסרה', 'הוסר אחרי התפיסה: begin נדחה, לא נשלח', 'false', public.hdm_broadcast_begin(x)::text);
  perform pg_temp.chk('הסרה', 'הוסר אחרי התפיסה: מסומן "הוסר"', 'skipped|unsubscribed', (select status || '|' || last_error from public.hdm_broadcast_recipients where id = x));

  -- לא נגע בשום דבר אחר
  perform pg_temp.chk('ללא שינוי', 'מנויים לא השתנו', subs_before, (select md5(string_agg(to_jsonb(s)::text, ',' order by profile_id)) from public.hdm_subscriptions s));
  perform pg_temp.chk('ללא שינוי', 'מסלולים ומחירים לא השתנו', plans_before, (select md5(string_agg(to_jsonb(p)::text, ',' order by plan)) from public.hdm_plans p));
  perform pg_temp.chk('ללא שינוי', 'הטיוטה הראשונה עדיין טיוטה', 'draft', (select status from public.hdm_broadcasts order by id limit 1));
end $$;
select n, area as "תחום", name as "בדיקה", exp as "צפוי", got as "התקבל", case when ok then '✅' else '❌' end as "עבר" from t_res order by n;
select 'סיכום: עברו ' || count(*) filter (where ok) || ' מתוך ' || count(*) as "סיכום" from t_res;
rollback;
