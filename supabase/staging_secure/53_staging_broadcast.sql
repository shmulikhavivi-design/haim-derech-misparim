-- =====================================================================
-- חיים דרך מספרים — דיוור מרוכז מלוח הניהול (בקשת הבעלים 7.12.2026).
-- אותו קובץ בדיוק רץ ב-Staging (53_staging_broadcast.sql) ואחר כך ב-Production.
--
-- מה נוסף (רק טבלאות ופונקציות חדשות — שום טבלה קיימת לא משתנה):
--   • hdm_marketing_prefs        — הסכמה לדיוור לכל משתמש (ברירת מחדל: אין הסכמה), מועד ההסכמה/ההסרה, אסימון הסרה אישי.
--   • hdm_broadcasts             — טיוטות ושליחות (כותרת, תוכן, קהל, סטטוס, מועדים).
--   • hdm_broadcast_recipients   — נמען אחד לכל משתמש בכל שליחה (מונע שליחה כפולה), סטטוס לכל נמען.
--   • hdm_broadcast_settings     — מגבלת שליחה יומית (ברירת מחדל 250 — מתחת למגבלת 300 ביום של Brevo בחינם).
--   • פונקציות מנהל (רק hdm_admins): ספירת נמענים, טיוטה, ניסיון לכתובת של המנהל, שליחה עם אישור מספר הנמענים, ביטול, היסטוריה.
--   • פונקציות משתמש: מצב ההסכמה שלי / שינוי ההסכמה; הסרה לפי אסימון (גם בלי התחברות — מהקישור במייל).
--   • פונקציות לשולח (service_role בלבד): תפיסת נמענים לשליחה וסימון תוצאה.
--   • טיוטה ראשונה: "❤️ מתנה חדשה…" — טיוטה בלבד, לא נשלחת.
--   • אין משימה מתוזמנת בשלב הזה (שליחה אוטומטית כבויה). השולח פועל רק כשמנהל לוחץ בלוח הניהול.
--     הפעלה אוטומטית — קובץ נפרד (26c), רק באישור הבעלים.
-- גרסת שולח: hdm_broadcast_claim_v2 — שולח מגרסה קודמת (אם נפרס) נכשל כבר בשלב הראשון ולא שולח כלום.
-- מניעת שליחה כפולה: כל נמען עובר pending → sending (רגע לפני השליחה, אטומית) → sent / failed. נמען שכבר "sending"
--   לא נשלח שוב לעולם — גם בתקלת תקשורת (תוצאה לא ידועה = failed, בלי ניסיון חוזר). רק 429 של Brevo (לא התקבל) חוזר לתור.
-- ביטול / הסרה: נבדקים שוב רגע לפני כל מייל (hdm_broadcast_begin). מייל לא יוצא לנמען שהוסר או לשליחה שבוטלה.
-- מי מקבל: רק משתמש שאישר דיוור בעצמו, עם מייל מאומת, חשבון ופרופיל קיימים, לא חסום גיל, לא משתמש בדיקה,
-- ושלא הסיר את עצמו. הסרה אחרי שהשליחה התחילה — המייל לא יישלח אליו.
-- מה לא משתנה: מנויים, חיובים, Plus ידני, מסלולים, הרשאות משתמשים, פרופילים, שיחות.
-- "הכול או כלום". הרצה חוזרת נעצרת בלי לשנות דבר.
-- ביטול מלא (אם יידרש): drop table public.hdm_broadcast_recipients, public.hdm_broadcasts,
--   public.hdm_broadcast_settings, public.hdm_marketing_prefs cascade; ואת הפונקציות hdm_marketing_* / hdm_admin_broadcast_* / hdm_broadcast_*.
-- =====================================================================
begin;
do $$ begin
  if to_regclass('public.hdm_plans') is null or to_regclass('public.hdm_accounts') is null
     or (to_regclass('public.hdm_release_marker') is null and to_regclass('public.hdm_staging_marker') is null) then
    raise exception 'עצירה: זה לא מסד מאובטח של האפליקציה. שום דבר לא שונה.';
  end if;
  if to_regprocedure('public.hdm_am_i_admin()') is null or to_regclass('public.hdm_admins') is null then
    raise exception 'עצירה: לוח הניהול (hdm_admins) לא מותקן. שום דבר לא שונה.';
  end if;
  if to_regclass('public.hdm_broadcasts') is not null then
    raise exception 'עצירה: מערכת הדיוור כבר מותקנת. שום דבר לא שונה.';
  end if;
end $$;
create temp table hdm_bc_pre on commit drop as select
  (select count(*) from auth.users) u, (select count(*) from public.docs) d,
  (select md5(coalesce(string_agg(to_jsonb(s)::text, ',' order by s.profile_id), '')) from public.hdm_subscriptions s) s,
  (select md5(coalesce(string_agg(to_jsonb(p)::text, ',' order by p.plan), '')) from public.hdm_plans p) p,
  (select count(*) from public.hdm_admins) a;

-- ---------------------------------------------------------------------
-- 1. טבלאות
-- ---------------------------------------------------------------------
create table public.hdm_marketing_prefs (
  user_id       uuid primary key references auth.users(id) on delete cascade,
  opted_in      boolean not null default false,
  opted_in_at   timestamptz,
  opted_out_at  timestamptz,
  source        text,                                  -- settings / unsubscribe_link / one_click
  consent_text  text,                                  -- נוסח ההסכמה שאושר
  unsub_token   uuid not null unique default gen_random_uuid(),
  updated_at    timestamptz not null default now()
);
create table public.hdm_broadcasts (
  id           bigint generated always as identity primary key,
  subject      text not null check (length(btrim(subject)) between 1 and 150),
  body_text    text not null check (length(btrim(body_text)) between 1 and 5000),
  audience     text not null default 'all' check (audience in ('all', 'free', 'basic', 'plus', 'vip')),
  status       text not null default 'draft' check (status in ('draft', 'sending', 'sent', 'partial', 'canceled')),
  created_by   uuid,
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now(),
  queued_at    timestamptz,
  queued_by    uuid,
  finished_at  timestamptz,
  recipients   int not null default 0,
  last_test_at timestamptz
);
create table public.hdm_broadcast_recipients (
  id           bigint generated always as identity primary key,
  broadcast_id bigint not null references public.hdm_broadcasts(id) on delete cascade,
  user_id      uuid not null,
  is_test      boolean not null default false,
  status       text not null default 'pending' check (status in ('pending', 'sending', 'sent', 'failed', 'skipped')),
  attempts     int not null default 0,
  claimed_at   timestamptz,
  sent_at      timestamptz,
  last_error   text,
  created_at   timestamptz not null default now()
);
-- מניעת כפילות: משתמש אחד פעם אחת בכל שליחה (מיילי ניסיון — בנפרד)
create unique index hdm_broadcast_recipients_once on public.hdm_broadcast_recipients (broadcast_id, user_id) where not is_test;
create index hdm_broadcast_recipients_pending on public.hdm_broadcast_recipients (id) where status = 'pending';
create index hdm_broadcast_recipients_sent_at on public.hdm_broadcast_recipients (sent_at) where sent_at is not null;
create index hdm_broadcast_recipients_inflight on public.hdm_broadcast_recipients (claimed_at) where status = 'sending';
create table public.hdm_broadcast_settings (
  id          int primary key default 1 check (id = 1),
  daily_limit int not null default 250 check (daily_limit between 1 and 100000),
  per_run     int not null default 25  check (per_run between 1 and 500),
  paused      boolean not null default false     -- עצירת חירום: true = שום מייל (חוץ ממייל ניסיון למנהל) לא יוצא
);
insert into public.hdm_broadcast_settings default values;
alter table public.hdm_marketing_prefs      enable row level security;
alter table public.hdm_broadcasts           enable row level security;
alter table public.hdm_broadcast_recipients enable row level security;
alter table public.hdm_broadcast_settings   enable row level security;
revoke all on public.hdm_marketing_prefs, public.hdm_broadcasts, public.hdm_broadcast_recipients, public.hdm_broadcast_settings
  from public, anon, authenticated;

-- ---------------------------------------------------------------------
-- 2. מי זכאי לקבל דיוור (פנימי)
-- ---------------------------------------------------------------------
create function public.hdm_broadcast_eligible(p_audience text)
returns table (user_id uuid, email text, profile_id text, plan text)
language sql stable security definer set search_path = '' as $$
  select u.id, u.email::text, a.profile_id, public.hdm_plan_of(a.profile_id)
    from public.hdm_marketing_prefs m
    join auth.users u        on u.id = m.user_id
    join public.hdm_accounts a on a.auth_user_id = u.id
   where m.opted_in
     and u.email is not null and u.email like '%@%'
     and u.email_confirmed_at is not null
     and u.deleted_at is null
     and (u.banned_until is null or u.banned_until < now())
     and exists (select 1 from public.docs d where d.collection = 'profiles' and d.id = a.profile_id)
     and not public.hdm_is_age_blocked(a.profile_id)
     and not public.hdm_admin_is_test(u.id, u.email::text)
     and (coalesce(p_audience, 'all') = 'all' or public.hdm_plan_of(a.profile_id) = p_audience)
$$;
revoke all on function public.hdm_broadcast_eligible(text) from public, anon, authenticated;

create function public.hdm_broadcast_require_admin()
returns uuid language plpgsql stable security definer set search_path = '' as $$
begin
  if not public.hdm_am_i_admin() then
    raise exception 'HDM_NOT_ADMIN' using errcode = 'P0001', hint = 'רק מנהל מורשה יכול לנהל דיוור.';
  end if;
  return auth.uid();
end $$;
revoke all on function public.hdm_broadcast_require_admin() from public, anon, authenticated;

-- ---------------------------------------------------------------------
-- 3. משתמש: הסכמה לדיוור והסרה
-- ---------------------------------------------------------------------
create function public.hdm_marketing_get()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare m public.hdm_marketing_prefs%rowtype;
begin
  if auth.uid() is null then raise exception 'HDM_NOT_SIGNED_IN' using errcode = 'P0001'; end if;
  select * into m from public.hdm_marketing_prefs where user_id = auth.uid();
  return jsonb_build_object('optedIn', coalesce(m.opted_in, false), 'optedInAt', m.opted_in_at, 'optedOutAt', m.opted_out_at);
end $$;

create function public.hdm_marketing_set(p_opt_in boolean, p_consent_text text default null)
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
  -- הסרה: שום מייל שעוד לא נשלח לא יישלח
  if not p_opt_in then
    update public.hdm_broadcast_recipients set status = 'skipped', last_error = 'unsubscribed'
     where user_id = uid and status = 'pending' and not is_test;
  end if;
  return public.hdm_marketing_get();
end $$;

-- הסרה מהקישור במייל (גם בלי התחברות). מחזיר true אם האסימון תקין.
create function public.hdm_marketing_unsubscribe(p_token uuid, p_source text default 'unsubscribe_link')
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
  update public.hdm_broadcast_recipients set status = 'skipped', last_error = 'unsubscribed'
   where user_id = uid and status = 'pending' and not is_test;
  return true;
end $$;

-- ---------------------------------------------------------------------
-- 4. מנהל
-- ---------------------------------------------------------------------
create function public.hdm_admin_broadcast_count(p_audience text default 'all')
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare s public.hdm_broadcast_settings%rowtype; sent24 int;
begin
  perform public.hdm_broadcast_require_admin();
  if coalesce(p_audience, 'all') not in ('all', 'free', 'basic', 'plus', 'vip') then raise exception 'HDM_INVALID_AUDIENCE' using errcode = 'P0001'; end if;
  select * into s from public.hdm_broadcast_settings where id = 1;
  select count(*) into sent24 from public.hdm_broadcast_recipients
   where sent_at > now() - interval '24 hours' or (status in ('sending', 'failed') and claimed_at > now() - interval '24 hours');
  return jsonb_build_object(
    'audience', coalesce(p_audience, 'all'),
    'count', (select count(*) from public.hdm_broadcast_eligible(p_audience)),
    'byPlan', (select coalesce(jsonb_object_agg(plan, n), '{}'::jsonb) from (select plan, count(*) n from public.hdm_broadcast_eligible('all') group by plan) x),
    'optedInTotal', (select count(*) from public.hdm_marketing_prefs where opted_in),
    'dailyLimit', s.daily_limit, 'sentLast24h', sent24, 'paused', s.paused, 'autoSend', false);
end $$;

create function public.hdm_admin_broadcast_save(p_id bigint, p_subject text, p_body text, p_audience text default 'all')
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare me uuid := public.hdm_broadcast_require_admin(); b public.hdm_broadcasts%rowtype;
begin
  if length(btrim(coalesce(p_subject, ''))) = 0 or length(btrim(coalesce(p_body, ''))) = 0 then
    raise exception 'HDM_EMPTY' using errcode = 'P0001', hint = 'חסרים כותרת או תוכן.';
  end if;
  if length(p_subject) > 150 or length(p_body) > 5000 then raise exception 'HDM_TOO_LONG' using errcode = 'P0001', hint = 'הכותרת או התוכן ארוכים מדי.'; end if;
  if coalesce(p_audience, 'all') not in ('all', 'free', 'basic', 'plus', 'vip') then raise exception 'HDM_INVALID_AUDIENCE' using errcode = 'P0001'; end if;
  if p_id is null then
    insert into public.hdm_broadcasts (subject, body_text, audience, created_by) values (btrim(p_subject), btrim(p_body), coalesce(p_audience, 'all'), me)
    returning * into b;
  else
    update public.hdm_broadcasts set subject = btrim(p_subject), body_text = btrim(p_body), audience = coalesce(p_audience, 'all'), updated_at = now()
     where id = p_id and status = 'draft' returning * into b;
    if b.id is null then raise exception 'HDM_NOT_DRAFT' using errcode = 'P0001', hint = 'אפשר לערוך רק טיוטה שעוד לא נשלחה.'; end if;
  end if;
  return jsonb_build_object('id', b.id, 'status', b.status);
end $$;

-- מייל ניסיון: רק לכתובת של המנהל המחובר (לא דורש הסכמה לדיוור — זו הכתובת שלו)
create function public.hdm_admin_broadcast_test(p_id bigint)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare me uuid := public.hdm_broadcast_require_admin(); b public.hdm_broadcasts%rowtype; em text;
begin
  select * into b from public.hdm_broadcasts where id = p_id for update;
  if b.id is null then raise exception 'HDM_NOT_FOUND' using errcode = 'P0001'; end if;
  select email::text into em from auth.users where id = me;
  if em is null then raise exception 'HDM_NO_EMAIL' using errcode = 'P0001'; end if;
  if b.last_test_at > now() - interval '30 seconds' then
    raise exception 'HDM_TOO_SOON' using errcode = 'P0001', hint = 'מייל ניסיון נשלח לפני רגע. נסו שוב בעוד חצי דקה.';
  end if;
  insert into public.hdm_marketing_prefs (user_id) values (me) on conflict (user_id) do nothing;   -- לאסימון ההסרה במייל הניסיון
  insert into public.hdm_broadcast_recipients (broadcast_id, user_id, is_test) values (b.id, me, true);
  update public.hdm_broadcasts set last_test_at = now() where id = b.id;
  return jsonb_build_object('queued', true, 'to', em);
end $$;

-- שליחה: רק מטיוטה, רק אם מספר הנמענים שהמנהל אישר זהה למספר כרגע. כל נמען פעם אחת.
create function public.hdm_admin_broadcast_send(p_id bigint, p_expected_count int)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare me uuid := public.hdm_broadcast_require_admin(); b public.hdm_broadcasts%rowtype; n int;
begin
  select * into b from public.hdm_broadcasts where id = p_id for update;
  if b.id is null then raise exception 'HDM_NOT_FOUND' using errcode = 'P0001'; end if;
  if b.status <> 'draft' then raise exception 'HDM_ALREADY_SENT' using errcode = 'P0001', hint = 'המייל הזה כבר נשלח או בוטל.'; end if;
  select count(*) into n from public.hdm_broadcast_eligible(b.audience);
  if n = 0 then raise exception 'HDM_NO_RECIPIENTS' using errcode = 'P0001', hint = 'אין נמענים שאישרו קבלת דיוור.'; end if;
  if p_expected_count is distinct from n then
    raise exception 'HDM_COUNT_CHANGED' using errcode = 'P0001', hint = 'מספר הנמענים השתנה (' || n || '). אשרו שוב.';
  end if;
  insert into public.hdm_broadcast_recipients (broadcast_id, user_id)
  select b.id, e.user_id from public.hdm_broadcast_eligible(b.audience) e
  on conflict do nothing;
  update public.hdm_broadcasts set status = 'sending', queued_at = now(), queued_by = me, updated_at = now(),
         recipients = (select count(*) from public.hdm_broadcast_recipients where broadcast_id = b.id and not is_test)
   where id = b.id;
  return jsonb_build_object('id', b.id, 'status', 'sending', 'recipients', n);
end $$;

create function public.hdm_admin_broadcast_cancel(p_id bigint)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare me uuid := public.hdm_broadcast_require_admin(); b public.hdm_broadcasts%rowtype; n int;
begin
  select * into b from public.hdm_broadcasts where id = p_id for update;
  if b.id is null then raise exception 'HDM_NOT_FOUND' using errcode = 'P0001'; end if;
  if b.status not in ('draft', 'sending') then raise exception 'HDM_NOT_CANCELABLE' using errcode = 'P0001', hint = 'השליחה כבר הסתיימה.'; end if;
  update public.hdm_broadcast_recipients set status = 'skipped', last_error = 'canceled' where broadcast_id = b.id and status = 'pending';
  get diagnostics n = row_count;
  update public.hdm_broadcasts set status = 'canceled', finished_at = now(), updated_at = now() where id = b.id;
  return jsonb_build_object('id', b.id, 'status', 'canceled', 'notSent', n);
end $$;

create function public.hdm_admin_broadcast_list(p_limit int default 50)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  perform public.hdm_broadcast_require_admin();
  return (select coalesce(jsonb_agg(x order by x.id desc), '[]'::jsonb) from (
    select b.id, b.subject, b.body_text as body, b.audience, b.status, b.created_at as "createdAt", b.queued_at as "queuedAt",
           b.finished_at as "finishedAt", b.recipients, b.last_test_at as "lastTestAt",
           (select count(*) from public.hdm_broadcast_recipients r where r.broadcast_id = b.id and not r.is_test and r.status = 'sent')    as sent,
           (select count(*) from public.hdm_broadcast_recipients r where r.broadcast_id = b.id and not r.is_test and r.status = 'failed')  as failed,
           (select count(*) from public.hdm_broadcast_recipients r where r.broadcast_id = b.id and not r.is_test and r.status in ('pending', 'sending')) as pending,
           (select count(*) from public.hdm_broadcast_recipients r where r.broadcast_id = b.id and not r.is_test and r.status = 'skipped') as skipped,
           (select r.status from public.hdm_broadcast_recipients r where r.broadcast_id = b.id and r.is_test order by r.id desc limit 1) as "lastTestStatus"
      from public.hdm_broadcasts b order by b.id desc limit least(greatest(coalesce(p_limit, 50), 1), 200)) x);
end $$;

-- ---------------------------------------------------------------------
-- 5. השולח (פונקציית hdm-broadcast-mailer, service_role בלבד)
--    מצבי נמען: pending (לא נשלח) → sending (נשלח עכשיו ל-Brevo, אטומית) → sent / failed. skipped = לא יישלח.
--    כלל הזהב: נמען שעבר ל-sending לא חוזר ל-pending אלא אם Brevo החזיר 429 (= המייל לא התקבל אצלו).
-- ---------------------------------------------------------------------
-- תופס עד p_limit נמענים (ניסיונות קודם), בתוך המגבלה היומית. לא שולח ולא מסמן "נשלח" — רק שומר אותם לריצה הזו.
create function public.hdm_broadcast_claim_v2(p_limit int default 25)
returns table (id bigint, broadcast_id bigint, is_test boolean, to_email text, subject text, body_text text, unsub_token uuid)
language plpgsql volatile security definer set search_path = '' as $$
#variable_conflict use_column
declare s public.hdm_broadcast_settings%rowtype; room int;
begin
  select * into s from public.hdm_broadcast_settings where id = 1;
  -- מייל שנשלח ל-Brevo בלי תוצאה ידועה (קריסה / תקשורת): לא נשלח שוב לעולם — מסומן failed
  update public.hdm_broadcast_recipients r set status = 'failed', last_error = 'no_result_after_send (may have been delivered; never resent)'
   where r.status = 'sending' and r.claimed_at < now() - interval '15 minutes';
  -- הסרות שקרו בינתיים / משתמש שנמחק
  update public.hdm_broadcast_recipients r set status = 'skipped', last_error = 'unsubscribed'
   where r.status = 'pending' and not r.is_test
     and not exists (select 1 from public.hdm_marketing_prefs m where m.user_id = r.user_id and m.opted_in);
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
                      and (x.claimed_at is null or x.claimed_at < now() - interval '10 minutes')   -- נתפס ולא התחיל = לא נשלח; בטוח לתפוס שוב
                      and (x.is_test or (b.status = 'sending' and not s.paused))
                    order by x.is_test desc, x.id
                    limit least(greatest(coalesce(p_limit, s.per_run), 1), s.per_run, room)
                    for update of x skip locked)
    returning r.id, r.broadcast_id, r.is_test, r.user_id)
  select c.id, c.broadcast_id, c.is_test, u.email::text,
         case when c.is_test then '[ניסיון] ' || b.subject else b.subject end, b.body_text, m.unsub_token
    from c join public.hdm_broadcasts b on b.id = c.broadcast_id
           join auth.users u on u.id = c.user_id
           join public.hdm_marketing_prefs m on m.user_id = c.user_id
   order by c.id;
end $$;

-- רגע לפני כל מייל: pending → sending, אטומית, רק אם עדיין מותר לשלוח (השליחה לא בוטלה, לא בעצירת חירום,
-- והנמען עדיין מאשר דיוור). true = לשלוח עכשיו, פעם אחת. false = לא לשלוח (ואז הוא מסומן skipped אם צריך).
create function public.hdm_broadcast_begin(p_id bigint)
returns boolean language plpgsql volatile security definer set search_path = '' as $$
declare ok bigint; r public.hdm_broadcast_recipients%rowtype; why text;
begin
  update public.hdm_broadcast_recipients x set status = 'sending', claimed_at = now(), attempts = x.attempts + 1
   where x.id = p_id and x.status = 'pending'
     and (x.is_test
          or (exists (select 1 from public.hdm_broadcasts b where b.id = x.broadcast_id and b.status = 'sending')
              and not (select paused from public.hdm_broadcast_settings where id = 1)
              and exists (select 1 from public.hdm_marketing_prefs m where m.user_id = x.user_id and m.opted_in)))
     and exists (select 1 from auth.users u where u.id = x.user_id and u.email like '%@%' and u.deleted_at is null)
  returning x.id into ok;
  if ok is not null then return true; end if;
  select * into r from public.hdm_broadcast_recipients where id = p_id;
  if r.id is not null and r.status = 'pending' then
    why := case
      when not exists (select 1 from auth.users u where u.id = r.user_id and u.email like '%@%' and u.deleted_at is null) then 'no_email'
      when not r.is_test and not exists (select 1 from public.hdm_broadcasts b where b.id = r.broadcast_id and b.status = 'sending') then 'canceled'
      when not r.is_test and not exists (select 1 from public.hdm_marketing_prefs m where m.user_id = r.user_id and m.opted_in) then 'unsubscribed'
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

-- נמען שנתפס ולא נשלח בכלל (הריצה נעצרה לפניו): חוזר לתור. רק ממצב pending — לא נוגע במי שכבר נשלח.
create function public.hdm_broadcast_release(p_id bigint)
returns void language sql volatile security definer set search_path = '' as $$
  update public.hdm_broadcast_recipients set claimed_at = null where id = p_id and status = 'pending'
$$;

-- תוצאת השליחה (רק לנמען במצב sending).
-- p_retry = true רק כש-Brevo החזיר 429 (המייל לא התקבל): חוזר לתור (עד 5 ניסיונות). כל תוצאה אחרת — סופית.
create function public.hdm_broadcast_done(p_id bigint, p_ok boolean, p_error text default null, p_retry boolean default false)
returns void language plpgsql volatile security definer set search_path = '' as $$
declare bid bigint;
begin
  update public.hdm_broadcast_recipients r set
    status     = case when p_ok then 'sent' when p_retry and r.attempts < 5 then 'pending' else 'failed' end,
    sent_at    = case when p_ok then now() else r.sent_at end,
    claimed_at = case when not p_ok and p_retry and r.attempts < 5 then null else r.claimed_at end,
    last_error = case when p_ok then null else left(p_error, 300) end
   where r.id = p_id and r.status = 'sending'
  returning r.broadcast_id into bid;
  if bid is not null then perform public.hdm_broadcast_finalize(bid); end if;
end $$;

create function public.hdm_broadcast_finalize(p_bid bigint)
returns void language plpgsql volatile security definer set search_path = '' as $$
begin
  update public.hdm_broadcasts b set
    status = case when exists (select 1 from public.hdm_broadcast_recipients r where r.broadcast_id = b.id and not r.is_test and r.status = 'failed')
                  then 'partial' else 'sent' end,
    finished_at = now(), updated_at = now()
   where b.id = p_bid and b.status = 'sending'
     and not exists (select 1 from public.hdm_broadcast_recipients r where r.broadcast_id = b.id and not r.is_test and r.status in ('pending', 'sending'));
end $$;

-- ---------------------------------------------------------------------
-- 6. הרשאות
-- ---------------------------------------------------------------------
revoke all on function public.hdm_marketing_get(), public.hdm_marketing_set(boolean, text), public.hdm_marketing_unsubscribe(uuid, text),
  public.hdm_admin_broadcast_count(text), public.hdm_admin_broadcast_save(bigint, text, text, text), public.hdm_admin_broadcast_test(bigint),
  public.hdm_admin_broadcast_send(bigint, int), public.hdm_admin_broadcast_cancel(bigint), public.hdm_admin_broadcast_list(int),
  public.hdm_broadcast_claim_v2(int), public.hdm_broadcast_done(bigint, boolean, text, boolean), public.hdm_broadcast_finalize(bigint),
  public.hdm_broadcast_begin(bigint), public.hdm_broadcast_release(bigint)
  from public, anon, authenticated;
grant execute on function public.hdm_marketing_get(), public.hdm_marketing_set(boolean, text),
  public.hdm_admin_broadcast_count(text), public.hdm_admin_broadcast_save(bigint, text, text, text), public.hdm_admin_broadcast_test(bigint),
  public.hdm_admin_broadcast_send(bigint, int), public.hdm_admin_broadcast_cancel(bigint), public.hdm_admin_broadcast_list(int)
  to authenticated;
grant execute on function public.hdm_marketing_unsubscribe(uuid, text) to anon, authenticated, service_role;
grant execute on function public.hdm_broadcast_claim_v2(int), public.hdm_broadcast_done(bigint, boolean, text, boolean), public.hdm_broadcast_finalize(bigint),
  public.hdm_broadcast_begin(bigint), public.hdm_broadcast_release(bigint)
  to service_role;

-- ---------------------------------------------------------------------
-- 7. הטיוטה הראשונה — טיוטה בלבד, לא נשלחת
-- ---------------------------------------------------------------------
insert into public.hdm_broadcasts (subject, body_text, audience, status) values (
  '❤️ מתנה חדשה בחיים דרך מספרים – לייקים בחינם וללא הגבלה!',
  E'חדשות טובות! 🎉\n\nמעכשיו תוכלו לשלוח לייקים 🎯 ללא הגבלה ובחינם!\n\nראיתם מישהו או מישהי שמוצאים חן בעיניכם? לחצו 🎯 והראו עניין.\n\nאם גם הצד השני סימן אתכם – יש התאמה הדדית! ❤️\n\nרוצים להתחיל לדבר? הצטרפו לאחד ממסלולי המנויים שלנו ופתחו את הצ’אט.\n\nחיים דרך מספרים – אהבה היא לא מקרית!\n\nhttps://haimderechmisparim.com',
  'all', 'draft');

-- ---------------------------------------------------------------------
-- 8. שליחה אוטומטית כבויה: אין משימה מתוזמנת (ואם קיימת בשם הזה — מוסרת). הפעלה בקובץ נפרד 26c, רק באישור.
-- ---------------------------------------------------------------------
do $$ begin
  if to_regclass('cron.job') is not null then
    execute 'select cron.unschedule(jobid) from cron.job where jobname = ''hdm-broadcast-mailer''';
  end if;
end $$;

-- ---------------------------------------------------------------------
-- 9. בדיקות אחרי (נכשל = הכול מתבטל)
-- ---------------------------------------------------------------------
do $$
declare b hdm_bc_pre%rowtype; cron_on boolean := false;
begin
  select * into b from hdm_bc_pre;
  if b.u <> (select count(*) from auth.users) or b.d <> (select count(*) from public.docs) then raise exception 'עצירה: משתמשים / נתונים השתנו.'; end if;
  if b.s is distinct from (select md5(coalesce(string_agg(to_jsonb(s)::text, ',' order by s.profile_id), '')) from public.hdm_subscriptions s) then raise exception 'עצירה: מנויים השתנו.'; end if;
  if b.p is distinct from (select md5(coalesce(string_agg(to_jsonb(p)::text, ',' order by p.plan), '')) from public.hdm_plans p) then raise exception 'עצירה: מסלולים השתנו.'; end if;
  if b.a <> (select count(*) from public.hdm_admins) then raise exception 'עצירה: מנהלים השתנו.'; end if;
  if to_regclass('cron.job') is not null then
    execute 'select exists (select 1 from cron.job where jobname = ''hdm-broadcast-mailer'')' into cron_on;
    if cron_on then raise exception 'עצירה: שליחה אוטומטית אמורה להיות כבויה.'; end if;
  end if;
  if (select count(*) from public.hdm_marketing_prefs where opted_in) <> 0 then raise exception 'עצירה: אף משתמש לא אמור להיות מאושר לדיוור.'; end if;
  if (select count(*) from public.hdm_broadcasts where status <> 'draft') <> 0 or (select count(*) from public.hdm_broadcast_recipients) <> 0 then
    raise exception 'עצירה: נוצרה שליחה (אמורה להיות טיוטה בלבד).';
  end if;
  if has_function_privilege('anon', 'public.hdm_admin_broadcast_send(bigint, int)', 'execute')
     or has_function_privilege('authenticated', 'public.hdm_broadcast_claim_v2(int)', 'execute')
     or has_function_privilege('authenticated', 'public.hdm_broadcast_begin(bigint)', 'execute') then
    raise exception 'עצירה: הרשאות לא נכונות.';
  end if;
end $$;
do $$ begin
  if to_regclass('public.hdm_release_marker') is not null then
    insert into public.hdm_release_marker (version, note) values ('production_broadcast_v1', 'דיוור מרוכז מלוח הניהול (טיוטה ראשונה בלבד)');
  end if;
end $$;
commit;

select id, status, audience, subject from public.hdm_broadcasts order by id;
