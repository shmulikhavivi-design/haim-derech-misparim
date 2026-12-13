-- =====================================================================
-- חיים דרך מספרים — דיוור: שני סוגי הודעות (בקשת הבעלים 7.12.2026). עדכון למערכת שכבר מותקנת (26), לא התקנה מחדש.
-- אותו קובץ בדיוק רץ ב-Staging (55_staging_broadcast_kinds.sql) ואחר כך ב-Production.
--
--   • service   — הודעת שירות (לא פרסומית): לכל משתמש רשום עם מייל מאומת, חשבון ופרופיל, לא חסום גיל, לא משתמש בדיקה.
--                 לא דורשת אישור דיוור שיווקי. בלי קישור הסרה מדיוור שיווקי. השליחה דורשת אישור מפורש של המנהל
--                 שההודעה אינה כוללת תוכן פרסומי (p_service_ack).
--   • marketing — הודעה שיווקית: רק למי שאישר דיוור, עם קישור הסרה והסרה בלחיצה אחת (כמו היום).
--
-- מה משתנה: עמודה חדשה hdm_broadcasts.kind (ברירת מחדל marketing — כל מה שקיים נשאר שיווקי), והפונקציות של הדיוור.
--   השולח: hdm_broadcast_claim_v2 → hdm_broadcast_claim_v3 (מחזיר גם את סוג ההודעה). שולח מגרסה קודמת נכשל כבר בשלב
--   הראשון ולא שולח כלום — עד שתיפרס הגרסה החדשה של hdm-broadcast-mailer.
--   הטיוטה הראשונה (לייקים בחינם) הופכת להודעת שירות, בלי עידוד לרכישת מנוי — רק אם היא עדיין טיוטה שלא נערכה.
-- כל מנגנוני ההגנה נשארים: מנהלים בלבד, אישור לפי מספר נמענים, נמען אחד לכל שליחה, pending → sending → sent/failed,
--   בלי שליחה חוזרת בתקלה, בדיקת ביטול/הסרה/עצירת חירום רגע לפני כל מייל, מגבלה יומית, שליחה אוטומטית כבויה.
-- לא משנה: משתמשים, מנויים, תשלומים, מסלולים, לייקים, התאמות, שיחות, הסכמות קיימות לדיוור. לא שולח מיילים.
-- "הכול או כלום". הרצה חוזרת נעצרת בלי לשנות דבר.
-- =====================================================================
begin;
do $$ begin
  if to_regclass('public.hdm_release_marker') is null and to_regclass('public.hdm_staging_marker') is null then
    raise exception 'עצירה: זה לא מסד מאובטח של האפליקציה. שום דבר לא שונה.';
  end if;
  if to_regclass('public.hdm_broadcasts') is null or to_regprocedure('public.hdm_broadcast_begin(bigint)') is null then
    raise exception 'עצירה: מערכת הדיוור (26, הגרסה המתוקנת) לא מותקנת. שום דבר לא שונה.';
  end if;
  if exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'hdm_broadcasts' and column_name = 'kind') then
    raise exception 'עצירה: העדכון כבר הותקן. שום דבר לא שונה.';
  end if;
  if exists (select 1 from public.hdm_broadcast_recipients where status in ('pending', 'sending')) then
    raise exception 'עצירה: יש מיילים בתהליך שליחה. לחכות שיסתיימו (או לבטל) ואז להריץ. שום דבר לא שונה.';
  end if;
end $$;
create temp table hdm_bk_pre on commit drop as select
  (select count(*) from auth.users) u, (select count(*) from public.docs) d,
  (select md5(coalesce(string_agg(to_jsonb(s)::text, ',' order by s.profile_id), '')) from public.hdm_subscriptions s) s,
  (select md5(coalesce(string_agg(to_jsonb(p)::text, ',' order by p.plan), '')) from public.hdm_plans p) p,
  (select md5(coalesce(string_agg(to_jsonb(m)::text, ',' order by m.user_id), '')) from public.hdm_marketing_prefs m) m,
  (select md5(coalesce(string_agg(to_jsonb(r)::text, ',' order by r.id), '')) from public.hdm_broadcast_recipients r) r,
  (select count(*) from public.hdm_admins) a;

-- ---------------------------------------------------------------------
-- 1. סוג ההודעה
-- ---------------------------------------------------------------------
alter table public.hdm_broadcasts
  add column kind text not null default 'marketing' check (kind in ('service', 'marketing'));

-- ---------------------------------------------------------------------
-- 2. מי מקבל (פנימי)
-- ---------------------------------------------------------------------
drop function public.hdm_broadcast_eligible(text);
create function public.hdm_broadcast_eligible(p_audience text, p_kind text)
returns table (user_id uuid, email text, profile_id text, plan text)
language sql stable security definer set search_path = '' as $$
  select u.id, u.email::text, a.profile_id, public.hdm_plan_of(a.profile_id)
    from auth.users u
    join public.hdm_accounts a on a.auth_user_id = u.id
   where u.email is not null and u.email like '%@%'
     and u.email_confirmed_at is not null
     and u.deleted_at is null
     and (u.banned_until is null or u.banned_until < now())
     and exists (select 1 from public.docs d where d.collection = 'profiles' and d.id = a.profile_id)
     and not public.hdm_is_age_blocked(a.profile_id)
     and not public.hdm_admin_is_test(u.id, u.email::text)
     -- הודעה שיווקית: רק מי שאישר דיוור (והסרה גוברת תמיד). הודעת שירות: כל משתמש רשום עם מייל מאומת.
     and (p_kind = 'service'
          or (p_kind = 'marketing' and exists (select 1 from public.hdm_marketing_prefs m where m.user_id = u.id and m.opted_in)))
     and (coalesce(p_audience, 'all') = 'all' or public.hdm_plan_of(a.profile_id) = p_audience)
$$;

-- ---------------------------------------------------------------------
-- 3. מנהל
-- ---------------------------------------------------------------------
drop function public.hdm_admin_broadcast_count(text);
create function public.hdm_admin_broadcast_count(p_audience text default 'all', p_kind text default 'marketing')
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare s public.hdm_broadcast_settings%rowtype; sent24 int;
begin
  perform public.hdm_broadcast_require_admin();
  if coalesce(p_audience, 'all') not in ('all', 'free', 'basic', 'plus', 'vip') then raise exception 'HDM_INVALID_AUDIENCE' using errcode = 'P0001'; end if;
  if coalesce(p_kind, '') not in ('service', 'marketing') then raise exception 'HDM_INVALID_KIND' using errcode = 'P0001'; end if;
  select * into s from public.hdm_broadcast_settings where id = 1;
  select count(*) into sent24 from public.hdm_broadcast_recipients
   where sent_at > now() - interval '24 hours' or (status in ('sending', 'failed') and claimed_at > now() - interval '24 hours');
  return jsonb_build_object(
    'audience', coalesce(p_audience, 'all'), 'kind', p_kind,
    'count', (select count(*) from public.hdm_broadcast_eligible(p_audience, p_kind)),
    'serviceTotal', (select count(*) from public.hdm_broadcast_eligible('all', 'service')),
    'optedInTotal', (select count(*) from public.hdm_broadcast_eligible('all', 'marketing')),
    'dailyLimit', s.daily_limit, 'sentLast24h', sent24, 'paused', s.paused, 'autoSend', false);
end $$;

drop function public.hdm_admin_broadcast_save(bigint, text, text, text);
create function public.hdm_admin_broadcast_save(p_id bigint, p_subject text, p_body text, p_audience text default 'all', p_kind text default 'marketing')
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare me uuid := public.hdm_broadcast_require_admin(); b public.hdm_broadcasts%rowtype;
begin
  if length(btrim(coalesce(p_subject, ''))) = 0 or length(btrim(coalesce(p_body, ''))) = 0 then
    raise exception 'HDM_EMPTY' using errcode = 'P0001', hint = 'חסרים כותרת או תוכן.';
  end if;
  if length(p_subject) > 150 or length(p_body) > 5000 then raise exception 'HDM_TOO_LONG' using errcode = 'P0001', hint = 'הכותרת או התוכן ארוכים מדי.'; end if;
  if coalesce(p_audience, 'all') not in ('all', 'free', 'basic', 'plus', 'vip') then raise exception 'HDM_INVALID_AUDIENCE' using errcode = 'P0001'; end if;
  if coalesce(p_kind, '') not in ('service', 'marketing') then raise exception 'HDM_INVALID_KIND' using errcode = 'P0001', hint = 'יש לבחור סוג הודעה.'; end if;
  if p_id is null then
    insert into public.hdm_broadcasts (subject, body_text, audience, kind, created_by)
    values (btrim(p_subject), btrim(p_body), coalesce(p_audience, 'all'), p_kind, me) returning * into b;
  else
    update public.hdm_broadcasts set subject = btrim(p_subject), body_text = btrim(p_body), audience = coalesce(p_audience, 'all'),
           kind = p_kind, updated_at = now()
     where id = p_id and status = 'draft' returning * into b;
    if b.id is null then raise exception 'HDM_NOT_DRAFT' using errcode = 'P0001', hint = 'אפשר לערוך רק טיוטה שעוד לא נשלחה.'; end if;
  end if;
  return jsonb_build_object('id', b.id, 'status', b.status, 'kind', b.kind);
end $$;

-- שליחה: רק מטיוטה, רק אם מספר הנמענים שהמנהל אישר זהה למספר כרגע; הודעת שירות — רק עם אישור שאין בה תוכן פרסומי.
drop function public.hdm_admin_broadcast_send(bigint, int);
create function public.hdm_admin_broadcast_send(p_id bigint, p_expected_count int, p_service_ack boolean default false)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare me uuid := public.hdm_broadcast_require_admin(); b public.hdm_broadcasts%rowtype; n int;
begin
  select * into b from public.hdm_broadcasts where id = p_id for update;
  if b.id is null then raise exception 'HDM_NOT_FOUND' using errcode = 'P0001'; end if;
  if b.status <> 'draft' then raise exception 'HDM_ALREADY_SENT' using errcode = 'P0001', hint = 'המייל הזה כבר נשלח או בוטל.'; end if;
  if b.kind = 'service' and p_service_ack is not true then
    raise exception 'HDM_SERVICE_ACK' using errcode = 'P0001', hint = 'יש לאשר שהודעת השירות אינה כוללת תוכן פרסומי.';
  end if;
  select count(*) into n from public.hdm_broadcast_eligible(b.audience, b.kind);
  if n = 0 then raise exception 'HDM_NO_RECIPIENTS' using errcode = 'P0001', hint = 'אין נמענים מתאימים.'; end if;
  if p_expected_count is distinct from n then
    raise exception 'HDM_COUNT_CHANGED' using errcode = 'P0001', hint = 'מספר הנמענים השתנה (' || n || '). אשרו שוב.';
  end if;
  insert into public.hdm_broadcast_recipients (broadcast_id, user_id)
  select b.id, e.user_id from public.hdm_broadcast_eligible(b.audience, b.kind) e
  on conflict do nothing;
  update public.hdm_broadcasts set status = 'sending', queued_at = now(), queued_by = me, updated_at = now(),
         recipients = (select count(*) from public.hdm_broadcast_recipients where broadcast_id = b.id and not is_test)
   where id = b.id;
  return jsonb_build_object('id', b.id, 'status', 'sending', 'recipients', n, 'kind', b.kind);
end $$;

create or replace function public.hdm_admin_broadcast_list(p_limit int default 50)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  perform public.hdm_broadcast_require_admin();
  return (select coalesce(jsonb_agg(x order by x.id desc), '[]'::jsonb) from (
    select b.id, b.subject, b.body_text as body, b.audience, b.kind, b.status, b.created_at as "createdAt", b.queued_at as "queuedAt",
           b.finished_at as "finishedAt", b.recipients, b.last_test_at as "lastTestAt",
           (select count(*) from public.hdm_broadcast_recipients r where r.broadcast_id = b.id and not r.is_test and r.status = 'sent')    as sent,
           (select count(*) from public.hdm_broadcast_recipients r where r.broadcast_id = b.id and not r.is_test and r.status = 'failed')  as failed,
           (select count(*) from public.hdm_broadcast_recipients r where r.broadcast_id = b.id and not r.is_test and r.status in ('pending', 'sending')) as pending,
           (select count(*) from public.hdm_broadcast_recipients r where r.broadcast_id = b.id and not r.is_test and r.status = 'skipped') as skipped,
           (select r.status from public.hdm_broadcast_recipients r where r.broadcast_id = b.id and r.is_test order by r.id desc limit 1) as "lastTestStatus"
      from public.hdm_broadcasts b order by b.id desc limit least(greatest(coalesce(p_limit, 50), 1), 200)) x);
end $$;

-- ---------------------------------------------------------------------
-- 4. הסרה מדיוור שיווקי: עוצרת רק הודעות שיווקיות (הודעות שירות לא תלויות באישור דיוור)
-- ---------------------------------------------------------------------
create or replace function public.hdm_marketing_set(p_opt_in boolean, p_consent_text text default null)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare uid uuid := auth.uid();
begin
  if uid is null then raise exception 'HDM_NOT_SIGNED_IN' using errcode = 'P0001'; end if;
  if p_opt_in is null then raise exception 'HDM_INVALID' using errcode = 'P0001'; end if;
  insert into public.hdm_marketing_prefs as m (user_id, opted_in, opted_in_at, opted_out_at, source, consent_text, updated_at)
  values (uid, p_opt_in, case when p_opt_in then now() end, case when not p_opt_in then now() end, 'settings',
          case when p_opt_in then left(p_consent_text, 500) end, now())
  on conflict (user_id) do update set
    opted_in     = p_opt_in,
    opted_in_at  = case when p_opt_in and not m.opted_in then now() else m.opted_in_at end,
    opted_out_at = case when not p_opt_in and m.opted_in then now() else m.opted_out_at end,
    source       = 'settings',
    consent_text = case when p_opt_in then coalesce(left(p_consent_text, 500), m.consent_text) else m.consent_text end,
    updated_at   = now();
  if not p_opt_in then
    update public.hdm_broadcast_recipients r set status = 'skipped', last_error = 'unsubscribed'
     where r.user_id = uid and r.status = 'pending' and not r.is_test
       and exists (select 1 from public.hdm_broadcasts b where b.id = r.broadcast_id and b.kind = 'marketing');
  end if;
  return public.hdm_marketing_get();
end $$;

create or replace function public.hdm_marketing_unsubscribe(p_token uuid, p_source text default 'unsubscribe_link')
returns boolean language plpgsql volatile security definer set search_path = '' as $$
declare uid uuid;
begin
  if p_token is null then return false; end if;
  update public.hdm_marketing_prefs
     set opted_in = false, opted_out_at = case when opted_in then now() else coalesce(opted_out_at, now()) end,
         source = case when p_source in ('unsubscribe_link', 'one_click') then p_source else 'unsubscribe_link' end, updated_at = now()
   where unsub_token = p_token
  returning user_id into uid;
  if uid is null then return false; end if;
  update public.hdm_broadcast_recipients r set status = 'skipped', last_error = 'unsubscribed'
   where r.user_id = uid and r.status = 'pending' and not r.is_test
     and exists (select 1 from public.hdm_broadcasts b where b.id = r.broadcast_id and b.kind = 'marketing');
  return true;
end $$;

-- ---------------------------------------------------------------------
-- 5. השולח (service_role בלבד). claim_v3 מחזיר גם את סוג ההודעה; אסימון הסרה — רק בהודעה שיווקית.
-- ---------------------------------------------------------------------
drop function public.hdm_broadcast_claim_v2(int);
create function public.hdm_broadcast_claim_v3(p_limit int default 25)
returns table (id bigint, broadcast_id bigint, is_test boolean, kind text, to_email text, subject text, body_text text, unsub_token uuid)
language plpgsql volatile security definer set search_path = '' as $$
#variable_conflict use_column
declare s public.hdm_broadcast_settings%rowtype; room int;
begin
  select * into s from public.hdm_broadcast_settings where id = 1;
  -- מייל שנשלח ל-Brevo בלי תוצאה ידועה: לא נשלח שוב לעולם — failed
  update public.hdm_broadcast_recipients r set status = 'failed', last_error = 'no_result_after_send (may have been delivered; never resent)'
   where r.status = 'sending' and r.claimed_at < now() - interval '15 minutes';
  -- שיווקי: הסרות שקרו בינתיים
  update public.hdm_broadcast_recipients r set status = 'skipped', last_error = 'unsubscribed'
   where r.status = 'pending' and not r.is_test
     and exists (select 1 from public.hdm_broadcasts b where b.id = r.broadcast_id and b.kind = 'marketing')
     and not exists (select 1 from public.hdm_marketing_prefs m where m.user_id = r.user_id and m.opted_in);
  -- משתמש שנמחק / בלי מייל
  update public.hdm_broadcast_recipients r set status = 'skipped', last_error = 'no_email'
   where r.status = 'pending' and not exists (select 1 from auth.users u where u.id = r.user_id and u.email like '%@%' and u.deleted_at is null);
  perform public.hdm_broadcast_finalize(b.id) from public.hdm_broadcasts b where b.status = 'sending';
  room := greatest(s.daily_limit - (select count(*) from public.hdm_broadcast_recipients x
                                     where x.sent_at > now() - interval '24 hours'
                                        or (x.status in ('sending', 'failed') and x.claimed_at > now() - interval '24 hours')), 0);
  return query
  with c as (
    update public.hdm_broadcast_recipients r set claimed_at = now()
     where r.id in (select x.id from public.hdm_broadcast_recipients x
                     join public.hdm_broadcasts b on b.id = x.broadcast_id
                    where x.status = 'pending'
                      and (x.claimed_at is null or x.claimed_at < now() - interval '10 minutes')
                      and (x.is_test or (b.status = 'sending' and not s.paused))
                    order by x.is_test desc, x.id
                    limit least(greatest(coalesce(p_limit, s.per_run), 1), s.per_run, room)
                    for update of x skip locked)
    returning r.id, r.broadcast_id, r.is_test, r.user_id)
  select c.id, c.broadcast_id, c.is_test, b.kind, u.email::text,
         case when c.is_test then '[ניסיון] ' || b.subject else b.subject end, b.body_text,
         case when b.kind = 'marketing' then m.unsub_token end
    from c join public.hdm_broadcasts b on b.id = c.broadcast_id
           join auth.users u on u.id = c.user_id
           left join public.hdm_marketing_prefs m on m.user_id = c.user_id
   where b.kind = 'service' or m.unsub_token is not null
   order by c.id;
end $$;

-- רגע לפני כל מייל: pending → sending רק אם עדיין מותר (לא בוטל, לא בעצירת חירום; בשיווקי — הנמען עדיין מאשר דיוור)
create or replace function public.hdm_broadcast_begin(p_id bigint)
returns boolean language plpgsql volatile security definer set search_path = '' as $$
declare ok bigint; r public.hdm_broadcast_recipients%rowtype; k text; why text;
begin
  update public.hdm_broadcast_recipients x set status = 'sending', claimed_at = now(), attempts = x.attempts + 1
   where x.id = p_id and x.status = 'pending'
     and (x.is_test
          or (exists (select 1 from public.hdm_broadcasts b where b.id = x.broadcast_id and b.status = 'sending')
              and not (select paused from public.hdm_broadcast_settings where id = 1)
              and (exists (select 1 from public.hdm_broadcasts b where b.id = x.broadcast_id and b.kind = 'service')
                   or exists (select 1 from public.hdm_marketing_prefs m where m.user_id = x.user_id and m.opted_in))))
     and exists (select 1 from auth.users u where u.id = x.user_id and u.email like '%@%' and u.deleted_at is null)
  returning x.id into ok;
  if ok is not null then return true; end if;
  select * into r from public.hdm_broadcast_recipients where id = p_id;
  if r.id is not null and r.status = 'pending' then
    select kind into k from public.hdm_broadcasts where id = r.broadcast_id;
    why := case
      when not exists (select 1 from auth.users u where u.id = r.user_id and u.email like '%@%' and u.deleted_at is null) then 'no_email'
      when not r.is_test and not exists (select 1 from public.hdm_broadcasts b where b.id = r.broadcast_id and b.status = 'sending') then 'canceled'
      when not r.is_test and k = 'marketing'
           and not exists (select 1 from public.hdm_marketing_prefs m where m.user_id = r.user_id and m.opted_in) then 'unsubscribed'
      else null end;   -- עצירת חירום: נשאר בתור
    if why is not null then
      update public.hdm_broadcast_recipients set status = 'skipped', last_error = why where id = p_id and status = 'pending';
      perform public.hdm_broadcast_finalize(r.broadcast_id);
    else
      update public.hdm_broadcast_recipients set claimed_at = null where id = p_id and status = 'pending';
    end if;
  end if;
  return false;
end $$;

-- ---------------------------------------------------------------------
-- 6. הרשאות
-- ---------------------------------------------------------------------
revoke all on function public.hdm_broadcast_eligible(text, text), public.hdm_admin_broadcast_count(text, text),
  public.hdm_admin_broadcast_save(bigint, text, text, text, text), public.hdm_admin_broadcast_send(bigint, int, boolean),
  public.hdm_admin_broadcast_list(int), public.hdm_marketing_set(boolean, text), public.hdm_marketing_unsubscribe(uuid, text),
  public.hdm_broadcast_claim_v3(int), public.hdm_broadcast_begin(bigint)
  from public, anon, authenticated;
grant execute on function public.hdm_admin_broadcast_count(text, text), public.hdm_admin_broadcast_save(bigint, text, text, text, text),
  public.hdm_admin_broadcast_send(bigint, int, boolean), public.hdm_admin_broadcast_list(int), public.hdm_marketing_set(boolean, text)
  to authenticated;
grant execute on function public.hdm_marketing_unsubscribe(uuid, text) to anon, authenticated, service_role;
grant execute on function public.hdm_broadcast_claim_v3(int), public.hdm_broadcast_begin(bigint) to service_role;

-- ---------------------------------------------------------------------
-- 7. הטיוטה על הלייקים בחינם → הודעת שירות, בלי עידוד לרכישת מנוי (רק אם עדיין טיוטה ולא נערכה)
-- ---------------------------------------------------------------------
update public.hdm_broadcasts set
  kind = 'service',
  subject = '🎯 עדכון בחיים דרך מספרים: לייקים בחינם וללא הגבלה',
  body_text = E'שלום,\n\nרצינו לעדכן שמעכשיו אפשר לשלוח לייקים 🎯 ללא הגבלה ובחינם, בכל המסלולים.\n\nראיתם מישהו או מישהי שמוצאים חן בעיניכם? לחצו 🎯 כדי להראות עניין.\n\nאם גם הצד השני סימן אתכם – תופיע אצלכם התאמה הדדית ❤️.\n\nחיים דרך מספרים – אהבה היא לא מקרית!\n\nhttps://haimderechmisparim.com',
  updated_at = now()
 where status = 'draft' and subject = '❤️ מתנה חדשה בחיים דרך מספרים – לייקים בחינם וללא הגבלה!'
   and body_text like '%רוצים להתחיל לדבר? הצטרפו לאחד ממסלולי המנויים שלנו%';

-- ---------------------------------------------------------------------
-- 8. בדיקות אחרי (נכשל = הכול מתבטל)
-- ---------------------------------------------------------------------
do $$
declare b hdm_bk_pre%rowtype; cron_on boolean := false;
begin
  select * into b from hdm_bk_pre;
  if b.u <> (select count(*) from auth.users) or b.d <> (select count(*) from public.docs) then raise exception 'עצירה: משתמשים / נתונים השתנו.'; end if;
  if b.s is distinct from (select md5(coalesce(string_agg(to_jsonb(s)::text, ',' order by s.profile_id), '')) from public.hdm_subscriptions s) then raise exception 'עצירה: מנויים השתנו.'; end if;
  if b.p is distinct from (select md5(coalesce(string_agg(to_jsonb(p)::text, ',' order by p.plan), '')) from public.hdm_plans p) then raise exception 'עצירה: מסלולים השתנו.'; end if;
  if b.m is distinct from (select md5(coalesce(string_agg(to_jsonb(m)::text, ',' order by m.user_id), '')) from public.hdm_marketing_prefs m) then raise exception 'עצירה: הסכמות דיוור השתנו.'; end if;
  if b.r is distinct from (select md5(coalesce(string_agg(to_jsonb(r)::text, ',' order by r.id), '')) from public.hdm_broadcast_recipients r) then raise exception 'עצירה: נמענים השתנו.'; end if;
  if b.a <> (select count(*) from public.hdm_admins) then raise exception 'עצירה: מנהלים השתנו.'; end if;
  if exists (select 1 from public.hdm_broadcasts where status <> 'draft' and kind <> 'marketing') then raise exception 'עצירה: הודעה שכבר נשלחה שונתה.'; end if;
  if to_regclass('cron.job') is not null then
    execute 'select exists (select 1 from cron.job where jobname = ''hdm-broadcast-mailer'')' into cron_on;
    if cron_on then raise exception 'עצירה: שליחה אוטומטית אמורה להיות כבויה.'; end if;
  end if;
  if has_function_privilege('anon', 'public.hdm_admin_broadcast_send(bigint, int, boolean)', 'execute')
     or has_function_privilege('authenticated', 'public.hdm_broadcast_claim_v3(int)', 'execute')
     or has_function_privilege('authenticated', 'public.hdm_broadcast_begin(bigint)', 'execute')
     or has_function_privilege('authenticated', 'public.hdm_broadcast_eligible(text, text)', 'execute')
     or has_function_privilege('anon', 'public.hdm_broadcast_eligible(text, text)', 'execute')
     or to_regprocedure('public.hdm_broadcast_claim_v2(int)') is not null then
    raise exception 'עצירה: הרשאות לא נכונות.';
  end if;
end $$;
do $$ begin
  if to_regclass('public.hdm_release_marker') is not null then
    insert into public.hdm_release_marker (version, note) values ('production_broadcast_kinds_v1', 'דיוור: הודעות שירות והודעות שיווקיות');
  end if;
end $$;
commit;

select id, kind, status, audience, subject from public.hdm_broadcasts order by id;
