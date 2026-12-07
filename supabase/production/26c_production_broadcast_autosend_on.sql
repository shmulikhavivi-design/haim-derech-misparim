-- =====================================================================
-- PR #51 — הפעלת שליחה אוטומטית (משימה מתוזמנת כל 5 דקות לפונקציה hdm-broadcast-mailer).
-- ⛔ לא להריץ עכשיו. רק באישור מפורש של הבעלים, אחרי שמייל הניסיון עבר.
-- בלי הקובץ הזה המיילים יוצאים רק כשמנהל פותח את מסך "📧 שליחת מייל למשתמשים" (מנות של 10, כל 15 שניות כל עוד המסך פתוח).
-- ביטול: select cron.unschedule('hdm-broadcast-mailer');
-- =====================================================================
begin;
do $$
declare ref text := case when to_regclass('public.hdm_staging_marker') is not null then 'ousepgdvzammgkxkweze' else 'qtspzigjlbtckqfyaubp' end; ok boolean := false;
begin
  if to_regclass('public.hdm_broadcasts') is null then raise exception 'עצירה: מערכת הדיוור לא מותקנת.'; end if;
  if to_regclass('cron.job') is null or to_regclass('vault.decrypted_secrets') is null then raise exception 'עצירה: pg_cron / vault לא קיימים.'; end if;
  execute 'select exists (select 1 from vault.decrypted_secrets where name = ''hdm_cron_secret'' and length(decrypted_secret) >= 32)' into ok;
  if not ok then raise exception 'עצירה: חסר hdm_cron_secret ב-Vault.'; end if;
  execute 'select cron.unschedule(jobid) from cron.job where jobname = ''hdm-broadcast-mailer''';
  execute 'select cron.schedule($1, $2, $3)' using 'hdm-broadcast-mailer', '*/5 * * * *', format($job$
    select net.http_post(
      url := 'https://%s.supabase.co/functions/v1/hdm-broadcast-mailer',
      headers := jsonb_build_object('content-type', 'application/json',
                   'x-hdm-cron', (select decrypted_secret from vault.decrypted_secrets where name = 'hdm_cron_secret')),
      body := '{}'::jsonb, timeout_milliseconds := 60000);
  $job$, ref);
end $$;
commit;
select jobname, schedule, active from cron.job where jobname = 'hdm-broadcast-mailer';
