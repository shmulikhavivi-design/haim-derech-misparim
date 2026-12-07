-- =====================================================================
-- חיים דרך מספרים — בדיקות: הודעות שירות מול הודעות שיווקיות (אחרי 55_staging_broadcast_kinds.sql).
-- משתמשים מומצאים בלבד, שום מייל לא נשלח (השולח מדומה). הכול מתבטל בסוף.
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
  pfx text := 'bk' || substr(md5(random()::text), 1, 6);
  uA uuid := gen_random_uuid(); uY uuid := gen_random_uuid(); uN uuid := gen_random_uuid(); uU uuid := gen_random_uuid(); uO uuid := gen_random_uuid();
  pA text; pY text; pN text; pU text; pO text; r text; j jsonb; bs bigint; bm bigint; n int; x bigint; i int;
  req text := public.hdm_required_terms_version();
  subs_before text := (select md5(coalesce(string_agg(to_jsonb(s)::text, ',' order by profile_id), '')) from public.hdm_subscriptions s);
begin
  -- A מנהל · Y אישר דיוור שיווקי · N לא אישר · O אישר ואחר כך הסיר · U לא אימת מייל
  insert into auth.users (id, email, aud, role, created_at, email_confirmed_at, raw_user_meta_data)
  select u, pfx || '_' || k || '@hdm-test.example.com', 'authenticated', 'authenticated', now(), case when k = 'u' then null else now() end, '{}'::jsonb
    from unnest(array[uA, uY, uN, uU, uO], array['a','y','n','u','o']) as t(u, k);
  insert into public.hdm_consents (user_id, version, source) select u, req, 'signup' from unnest(array[uA, uY, uN, uU, uO]) u;
  pA := substr(pg_temp.as_user(uA, 'select public.hdm_claim_profile()'), 4); pY := substr(pg_temp.as_user(uY, 'select public.hdm_claim_profile()'), 4);
  pN := substr(pg_temp.as_user(uN, 'select public.hdm_claim_profile()'), 4); pU := substr(pg_temp.as_user(uU, 'select public.hdm_claim_profile()'), 4);
  pO := substr(pg_temp.as_user(uO, 'select public.hdm_claim_profile()'), 4);
  for i in 1 .. 5 loop
    perform pg_temp.as_user((array[uA, uY, uN, uU, uO])[i], format($q$ insert into public.docs values ('profiles', %L, '{"currentName":"בדיקה","birthdate":"1988-09-21","birthFirstName":"עמית","birthLastName":"רז"}') returning id $q$, (array[pA, pY, pN, pU, pO])[i]));
  end loop;
  insert into public.hdm_admins (auth_user_id, note) values (uA, 'בדיקה');
  perform pg_temp.as_user(uY, 'select public.hdm_marketing_set(true, ''אישור'')::text');
  perform pg_temp.as_user(uO, 'select public.hdm_marketing_set(true, ''אישור'')::text');
  perform pg_temp.as_user(uO, 'select public.hdm_marketing_set(false)::text');

  -- ---- מי מקבל ----
  perform pg_temp.chk('נמענים', 'שירות: כל רשום עם מייל מאומת (Y, N, O) — בלי U שלא אימת', '3', (select count(*)::text from public.hdm_broadcast_eligible('all', 'service') e where e.user_id in (uY, uN, uU, uO)));
  perform pg_temp.chk('נמענים', 'שירות: גם מי שהסיר את עצמו מדיוור שיווקי', '1', (select count(*)::text from public.hdm_broadcast_eligible('all', 'service') e where e.user_id = uO));
  perform pg_temp.chk('נמענים', 'שיווקי: רק מי שאישר (Y)', '1', (select count(*)::text from public.hdm_broadcast_eligible('all', 'marketing') e where e.user_id in (uA, uY, uN, uU, uO)));
  perform pg_temp.chk('נמענים', 'שיווקי: מי שהסיר — לא מקבל', '0', (select count(*)::text from public.hdm_broadcast_eligible('all', 'marketing') e where e.user_id = uO));
  j := substr(pg_temp.as_user(uA, 'select public.hdm_admin_broadcast_count(''all'', ''service'')::text'), 4)::jsonb;
  perform pg_temp.chk('נמענים', 'ספירה למנהל לפי סוג', 'ok', case when (j->>'count')::int >= 3 and (j->>'kind') = 'service' and j ? 'serviceTotal' and j ? 'optedInTotal' then 'ok' else j::text end);
  perform pg_temp.chk('נמענים', 'סוג לא מוכר — נדחה', 'err:HDM_INVALID_KIND%', pg_temp.as_user(uA, 'select public.hdm_admin_broadcast_count(''all'', ''x'')::text'));
  perform pg_temp.chk('הרשאות', 'משתמש רגיל — ספירה נחסמת', 'err:HDM_NOT_ADMIN%', pg_temp.as_user(uY, 'select public.hdm_admin_broadcast_count(''all'', ''service'')::text'));
  perform pg_temp.chk('הרשאות', 'האפליקציה לא יכולה לתפוס נמענים', 'err:permission denied%', pg_temp.as_user(uY, 'select count(*)::text from public.hdm_broadcast_claim_v3(5)'));

  -- ---- הודעת שירות ----
  r := pg_temp.as_user(uA, 'select (public.hdm_admin_broadcast_save(null, ''עדכון שירות'', ''תוכן'', ''all'', ''service'')->>''id'')'); bs := substr(r, 4)::bigint;
  perform pg_temp.chk('שירות', 'נשמרה כהודעת שירות', 'service|draft', (select kind || '|' || status from public.hdm_broadcasts where id = bs));
  n := (substr(pg_temp.as_user(uA, 'select public.hdm_admin_broadcast_count(''all'', ''service'')->>''count'''), 4))::int;
  perform pg_temp.chk('שירות', 'שליחה בלי אישור "אין תוכן פרסומי" — נחסמת', 'err:HDM_SERVICE_ACK%', pg_temp.as_user(uA, format('select public.hdm_admin_broadcast_send(%s, %s)::text', bs, n)));
  perform pg_temp.chk('שירות', 'נשארה טיוטה', 'draft', (select status from public.hdm_broadcasts where id = bs));
  perform pg_temp.chk('שירות', 'שליחה עם אישור', 'ok:%"kind": "service"%', pg_temp.as_user(uA, format('select public.hdm_admin_broadcast_send(%s, %s, true)::text', bs, n)));
  perform pg_temp.chk('שירות', 'גם מי שלא אישר דיוור / הסיר — ברשימה', '2', (select count(*)::text from public.hdm_broadcast_recipients where broadcast_id = bs and user_id in (uN, uO)));
  perform pg_temp.chk('שירות', 'מי שלא אימת מייל — לא ברשימה', '0', (select count(*)::text from public.hdm_broadcast_recipients where broadcast_id = bs and user_id = uU));
  -- הסרה מדיוור שיווקי לא עוצרת הודעת שירות
  perform pg_temp.as_user(uY, 'select public.hdm_marketing_set(false)::text');
  perform pg_temp.chk('שירות', 'הסרה משיווקי לא מבטלת הודעת שירות', 'pending', (select status from public.hdm_broadcast_recipients where broadcast_id = bs and user_id = uY));
  perform pg_temp.as_user(uY, 'select public.hdm_marketing_set(true, ''אישור'')::text');
  perform pg_temp.chk('ללא שינוי', 'מנויים לא השתנו', subs_before, (select md5(coalesce(string_agg(to_jsonb(s)::text, ',' order by profile_id), '')) from public.hdm_subscriptions s));
end $$;
-- (המשך בבלוק נפרד: בדיקת השולח)
do $$
declare uA uuid; bs bigint; bm bigint; r text; x bigint; n int; tok uuid; c record; kinds text := ''; toks text := '';
begin
  select a.auth_user_id into uA from public.hdm_admins a join auth.users u on u.id = a.auth_user_id where u.email like 'bk%_a@hdm-test.example.com' limit 1;
  select id into bs from public.hdm_broadcasts where subject = 'עדכון שירות' order by id desc limit 1;
  for c in select * from public.hdm_broadcast_claim_v3(25) loop
    if c.broadcast_id = bs then kinds := kinds || c.kind || ','; toks := toks || coalesce(c.unsub_token::text, 'none') || ','; end if;
  end loop;
  perform pg_temp.chk('שולח', 'שירות: השולח מקבל kind=service', 'service,%', kinds);
  perform pg_temp.chk('שולח', 'שירות: בלי אסימון הסרה משיווקי (לאף נמען)', 'none,none,none,%', toks);
  perform pg_temp.chk('שולח', 'שירות: אין אף אסימון', '0', (length(toks) - length(replace(toks, '-', '')))::text);
  -- begin להודעת שירות לא בודק אישור דיוור (מי שהסיר — עדיין מקבל)
  x := (select r2.id from public.hdm_broadcast_recipients r2 join auth.users u on u.id = r2.user_id where r2.broadcast_id = bs and u.email like 'bk%_o@hdm-test.example.com');
  perform pg_temp.chk('שולח', 'שירות: begin מאשר גם למי שהסיר משיווקי', 'true', public.hdm_broadcast_begin(x)::text);
  perform public.hdm_broadcast_done(x, true);
  perform pg_temp.chk('שולח', 'שירות: נשלח פעם אחת', 'sent', (select status from public.hdm_broadcast_recipients where id = x));
  perform pg_temp.chk('שולח', 'שירות: begin שני — נדחה (בלי כפילות)', 'false', public.hdm_broadcast_begin(x)::text);
  -- ביטול הודעת שירות באמצע: אף מייל נוסף לא יוצא
  perform pg_temp.as_user(uA, format('select public.hdm_admin_broadcast_cancel(%s)::text', bs));
  perform pg_temp.chk('שולח', 'שירות: אחרי ביטול — אין נמענים שממתינים', '0', (select count(*)::text from public.hdm_broadcast_recipients where broadcast_id = bs and status in ('pending', 'sending')));

  -- ---- הודעה שיווקית ----
  r := pg_temp.as_user(uA, 'select (public.hdm_admin_broadcast_save(null, ''מבצע'', ''תוכן'', ''all'', ''marketing'')->>''id'')'); bm := substr(r, 4)::bigint;
  n := (substr(pg_temp.as_user(uA, 'select public.hdm_admin_broadcast_count(''all'', ''marketing'')->>''count'''), 4))::int;
  perform pg_temp.chk('שיווקי', 'שליחה (לא דורשת אישור שירות)', 'ok:%"kind": "marketing"%', pg_temp.as_user(uA, format('select public.hdm_admin_broadcast_send(%s, %s)::text', bm, n)));
  perform pg_temp.chk('שיווקי', 'מי שלא אישר / הסיר — לא ברשימה', '0', (select count(*)::text from public.hdm_broadcast_recipients r2 join auth.users u on u.id = r2.user_id
                                                                       where r2.broadcast_id = bm and (u.email like 'bk%_n@hdm-test.example.com' or u.email like 'bk%_o@hdm-test.example.com')));
  kinds := ''; toks := '';
  for c in select * from public.hdm_broadcast_claim_v3(25) loop
    if c.broadcast_id = bm then kinds := kinds || c.kind || ','; toks := toks || case when c.unsub_token is null then 'none' else 'token' end || ','; end if;
  end loop;
  perform pg_temp.chk('שיווקי', 'השולח מקבל kind=marketing עם אסימון הסרה', 'marketing,|token,', kinds || '|' || toks);
  -- הסרה אחרי שהשולח תפס: לא נשלח
  x := (select r2.id from public.hdm_broadcast_recipients r2 join auth.users u on u.id = r2.user_id where r2.broadcast_id = bm and u.email like 'bk%_y@hdm-test.example.com');
  tok := (select m.unsub_token from public.hdm_marketing_prefs m join auth.users u on u.id = m.user_id where u.email like 'bk%_y@hdm-test.example.com');
  perform pg_temp.chk('שיווקי', 'קישור ההסרה עובד', 'ok:true', pg_temp.as_user(null, format('select public.hdm_marketing_unsubscribe(%L)::text', tok)));
  perform pg_temp.chk('שיווקי', 'אחרי הסרה: begin נדחה', 'false', public.hdm_broadcast_begin(x)::text);
  perform pg_temp.chk('שיווקי', 'אחרי הסרה: מסומן "הוסר", לא נשלח', 'skipped|unsubscribed', (select status || '|' || last_error from public.hdm_broadcast_recipients where id = x));

  -- ---- היסטוריה + שמירת סוג ----
  perform pg_temp.chk('היסטוריה', 'ההיסטוריה מציגה את סוג ההודעה', 'service|marketing', (select string_agg(x2->>'kind', '|' order by (x2->>'id')::bigint)
       from jsonb_array_elements(substr(pg_temp.as_user(uA, 'select public.hdm_admin_broadcast_list()::text'), 4)::jsonb) x2 where (x2->>'id')::bigint in (bs, bm)));
  perform pg_temp.chk('היסטוריה', 'אי אפשר לשנות סוג אחרי שליחה', 'err:HDM_NOT_DRAFT%', pg_temp.as_user(uA, format('select public.hdm_admin_broadcast_save(%s, ''x'', ''y'', ''all'', ''service'')::text', bm)));
end $$;
select n, area as "תחום", name as "בדיקה", exp as "צפוי", got as "התקבל", case when ok then '✅' else '❌' end as "עבר" from t_res order by n;
select 'סיכום: עברו ' || count(*) filter (where ok) || ' מתוך ' || count(*) as "סיכום" from t_res;
rollback;
