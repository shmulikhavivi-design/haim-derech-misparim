-- =====================================================================
-- PR #51 — התקנה חלק ב׳ מתוך ב׳: הטיוטה הראשונה (טיוטה בלבד, לא נשלחת) + משימה מתוזמנת לשולח + סימון גרסה.
-- להריץ רק אחרי שחלק א׳ הצליח ואחרי פריסת הפונקציה hdm-broadcast-mailer.
-- טרנזקציה עצמאית ("הכול או כלום"). לא שולח מיילים. הרצה חוזרת נעצרת.
-- =====================================================================
begin;
do $$ begin
  if to_regclass('public.hdm_release_marker') is null and to_regclass('public.hdm_staging_marker') is null then
    raise exception 'עצירה: זה לא מסד מאובטח של האפליקציה. שום דבר לא שונה.';
  end if;
  if to_regclass('public.hdm_broadcasts') is null or to_regprocedure('public.hdm_broadcast_claim(int)') is null then
    raise exception 'עצירה: קודם חלק א׳. שום דבר לא שונה.';
  end if;
  if exists (select 1 from public.hdm_broadcasts) then
    raise exception 'עצירה: חלק ב׳ כבר הותקן (יש כבר טיוטה). שום דבר לא שונה.';
  end if;
end $$;
create temp table hdm_bc_pre on commit drop as select
  (select count(*) from auth.users) u, (select count(*) from public.docs) d,
  (select md5(coalesce(string_agg(to_jsonb(s)::text, ',' order by s.profile_id), '')) from public.hdm_subscriptions s) s;

-- ---------------------------------------------------------------------
-- 7. הטיוטה הראשונה — טיוטה בלבד, לא נשלחת
-- ---------------------------------------------------------------------
insert into public.hdm_broadcasts (subject, body_text, audience, status) values (
  '❤️ מתנה חדשה בחיים דרך מספרים – לייקים בחינם וללא הגבלה!',
  E'חדשות טובות! 🎉\n\nמעכשיו תוכלו לשלוח לייקים 🎯 ללא הגבלה ובחינם!\n\nראיתם מישהו או מישהי שמוצאים חן בעיניכם? לחצו 🎯 והראו עניין.\n\nאם גם הצד השני סימן אתכם – יש התאמה הדדית! ❤️\n\nרוצים להתחיל לדבר? הצטרפו לאחד ממסלולי המנויים שלנו ופתחו את הצ’אט.\n\nחיים דרך מספרים – אהבה היא לא מקרית!\n\nhttps://haimderechmisparim.com',
  'all', 'draft');

-- ---------------------------------------------------------------------
-- 8. משימה מתוזמנת (רק אם pg_cron + hdm_cron_secret קיימים; אחרת — הודעה בלבד)
-- ---------------------------------------------------------------------
do $$
declare ref text := case when to_regclass('public.hdm_staging_marker') is not null then 'ousepgdvzammgkxkweze' else 'qtspzigjlbtckqfyaubp' end; ok boolean := false;
begin
  if to_regclass('cron.job') is not null and to_regclass('vault.decrypted_secrets') is not null then
    execute 'select exists (select 1 from vault.decrypted_secrets where name = ''hdm_cron_secret'' and length(decrypted_secret) >= 32)' into ok;
  end if;
  if not ok then
    raise notice 'pg_cron / hdm_cron_secret לא קיימים — המשימה המתוזמנת לא נוצרה (אפשר לשלוח מלוח הניהול).';
    return;
  end if;
  execute 'select cron.unschedule(jobid) from cron.job where jobname = ''hdm-broadcast-mailer''';
  execute 'select cron.schedule($1, $2, $3)' using 'hdm-broadcast-mailer', '*/5 * * * *', format($job$
    select net.http_post(
      url := 'https://%s.supabase.co/functions/v1/hdm-broadcast-mailer',
      headers := jsonb_build_object('content-type', 'application/json',
                   'x-hdm-cron', (select decrypted_secret from vault.decrypted_secrets where name = 'hdm_cron_secret')),
      body := '{}'::jsonb, timeout_milliseconds := 60000);
  $job$, ref);
end $$;

-- ---------------------------------------------------------------------
-- בדיקות אחרי (נכשל = הכול מתבטל)
-- ---------------------------------------------------------------------
do $$
declare b hdm_bc_pre%rowtype;
begin
  select * into b from hdm_bc_pre;
  if b.u <> (select count(*) from auth.users) or b.d <> (select count(*) from public.docs) then raise exception 'עצירה: משתמשים / נתונים השתנו.'; end if;
  if b.s is distinct from (select md5(coalesce(string_agg(to_jsonb(s)::text, ',' order by s.profile_id), '')) from public.hdm_subscriptions s) then raise exception 'עצירה: מנויים השתנו.'; end if;
  if (select count(*) from public.hdm_marketing_prefs where opted_in) <> 0 then raise exception 'עצירה: אף משתמש לא אמור להיות מאושר לדיוור.'; end if;
  if (select count(*) from public.hdm_broadcasts) <> 1 or (select count(*) from public.hdm_broadcasts where status <> 'draft') <> 0
     or (select count(*) from public.hdm_broadcast_recipients) <> 0 then
    raise exception 'עצירה: אמורה להיות טיוטה אחת בלבד, בלי נמענים.';
  end if;
end $$;
do $$ begin
  if to_regclass('public.hdm_release_marker') is not null then
    insert into public.hdm_release_marker (version, note) values ('production_broadcast_v1', 'דיוור מרוכז מלוח הניהול (טיוטה ראשונה בלבד)');
  end if;
end $$;
commit;

select id, status, audience, subject from public.hdm_broadcasts order by id;
