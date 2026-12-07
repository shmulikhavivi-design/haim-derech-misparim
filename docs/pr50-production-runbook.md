# PR #50 — הוראות פריסה ל-Production (🎯 בחינם, צ׳אט רק בתשלום)

**מסמך להעברה ל-ChatGPT.** ביצוע דרך החיבור הקיים ל-Supabase Production, בלי טוקן חדש.
פרויקט: **Haim Derech Misparim** (`qtspzigjlbtckqfyaubp`). לא להריץ על Staging (`ousepgdvzammgkxkweze`).

## כללים
- **אין כאן Edge Functions.** PR #50 = שינוי SQL אחד + עדכון האפליקציה (index.html). את האפליקציה Claude מפרסם אחרי שלב 3 ורק באישור הבעלים (מיזוג PR #50).
- להריץ כל קטע **כמות שהוא**, בשאילתה אחת, דרך **execute_sql** (לא apply_migration — הקובץ מנהל טרנזקציה משלו).
- לא לשנות שום שורה. לא לגעת במנויים, משתמשים, מחירים, שיחות או מיילים.
- כל שלב: להחזיר לבעלים את התוצאה המלאה. בכל ⛔ / שגיאה — לעצור ולא להמשיך.
- **לא לשלוח שום מייל ללקוחות.**

---

## שלב 1 — בדיקה מקדימה (קריאה בלבד, לא משנה כלום)

```sql
select
  to_regclass('public.hdm_release_marker') is not null                          as is_production,
  to_regclass('public.hdm_staging_marker') is null                              as not_staging,
  (select string_agg(plan||':'||price_agorot||':'||can_target||':'||can_chat, ' | ' order by sort_order) from public.hdm_plans) as plans,
  (select qual from pg_policies where schemaname='public' and tablename='docs' and policyname='chats_read') as chats_read,
  to_regprocedure('public.hdm_my_can_chat()') is not null                       as fn_exists,
  (select count(*) from public.hdm_subscriptions where source='manual' and plan='plus' and current_period_end is null and status='active') as manual_plus,
  (select count(*) from public.hdm_subscriptions where public.hdm_plan_of(profile_id) <> 'free') as paid_or_granted,
  (select md5(coalesce(string_agg(to_jsonb(s)::text, ',' order by s.profile_id), '')) from public.hdm_subscriptions s) as subs_md5,
  (select count(*) from auth.users) as users,
  (select count(*) from public.docs where collection='chats') as chats,
  exists (select 1 from pg_trigger where tgname = 'hdm_target_email_on_interest')  as target_email_trigger;
```

ובנוסף (קריאה בלבד) — המשימות המתוזמנות:
```sql
select jobname, schedule, active from cron.job order by jobname;
```

**צפוי:**
| עמודה | ערך |
|---|---|
| is_production / not_staging | `true` / `true` |
| plans | `free:0:false:false \| basic:2990:true:true \| plus:4890:true:true \| vip:7990:true:true` |
| chats_read | `((collection = 'chats'::text) AND hdm_pair_has(id, hdm_me()))` |
| fn_exists | `false` |

- לרשום בצד את `manual_plus`, `paid_or_granted`, `subs_md5`, `users`, `chats` — להשוואה בשלב 3.
- ⛔ **אם ברשימת המשימות יש משימה פעילה ששמה כולל `target` (התראת מייל על 🎯) — לעצור.** אחרי השינוי גם משתמשי חינם ישלחו 🎯, ומיילי "❤️ מישהו מתעניין בך!" ייצאו ללקוחות. צריך אישור הבעלים קודם.
- ⛔ אם `plans` או `chats_read` שונים מהצפוי — לעצור ולהחזיר את התוצאה.

---

## שלב 2 — השינוי (הקובץ `supabase/production/25_production_free_target.sql` מ-PR #50, מילה במילה)

מה הוא עושה: `free.can_target = true` (צ׳אט נשאר `false`), וקריאת שיחות רק במסלול שכולל צ׳אט.
"הכול או כלום": אם מנוי, משתמש, מחיר, נתון או כלל הרשאה אחר משתנים — הוא נעצר ושום דבר לא נשמר. הרצה חוזרת בטוחה.

```sql
-- =====================================================================
-- חיים דרך מספרים — מסלול חינם: 🎯 פתוח, צ'אט סגור (בקשת הבעלים 7.12.2026).
-- אותו קובץ בדיוק רץ ב-Staging (51_staging_free_target.sql) ואחר כך ב-Production.
--
-- מה משתנה (רק שני דברים):
--   1. hdm_plans: can_target = true במסלול free. can_chat נשאר false.
--      → משתמש חינמי שולח ומקבל 🎯 ללא הגבלה, גם מול משתמשים בתשלום.
--      → 🎯 הדדי לא פותח שיחה כשאחד הצדדים בחינם: hdm_open_chat_internal כבר בודק can_chat לכל צד (לא משתנה).
--   2. כלל הקריאה chats_read: קריאת שיחות רק למי שהמסלול שלו כולל צ'אט (can_chat).
--      → משתמש חינמי לא קורא הודעות (גם לא בקריאה ישירה למסד). שליחה כבר חסומה בטריגר (HDM_PLAN_INACTIVE).
--      → ההודעות עצמן לא נמחקות ולא משתנות; מי שישדרג יראה אותן שוב.
--
-- מה לא משתנה: מחירים, בסיסי / פלוס / VIP (כל העמודות), מנויים (כולל Plus שהוענק ידנית ללא הגבלת זמן),
-- תשלומים, כרטיסים, חידושים, משתמשים, פרופילים, 🎯 קיימים, התאמות ושיחות. hdm_send_target לא משתנה.
-- "הכול או כלום": כל בדיקה שנכשלת מבטלת הכול. הרצה חוזרת לא משנה כלום.
--
-- ביטול (אם יידרש):
--   update public.hdm_plans set can_target = false where plan = 'free';
--   drop policy chats_read on public.docs;   (ואחרי יצירת הכלל הישן: drop function public.hdm_my_can_chat();)
--   create policy chats_read on public.docs for select to authenticated
--     using (collection = 'chats' and public.hdm_pair_has(id, public.hdm_me()));
-- =====================================================================
-- repeatable read: הבדיקות לפני/אחרי רואות אותה תמונת מצב, כך שפעילות רגילה של משתמשים באותו רגע לא עוצרת את ההרצה.
begin isolation level repeatable read;
do $$ begin
  if to_regclass('public.hdm_plans') is null
     or (to_regclass('public.hdm_release_marker') is null and to_regclass('public.hdm_staging_marker') is null) then
    raise exception 'עצירה: זה לא מסד מאובטח של האפליקציה (לא Production ולא Staging). שום דבר לא שונה.';
  end if;
  if (select count(*) from public.hdm_plans where plan = 'free') <> 1 then raise exception 'עצירה: מסלול free לא נמצא.'; end if;
  if (select can_chat or rating_details or see_who_targeted or extended_analysis <> 'none' or price_agorot <> 0
        from public.hdm_plans where plan = 'free') then
    raise exception 'עצירה: מסלול free במצב לא צפוי (צ''אט / פירוט / מחיר). שום דבר לא שונה.';
  end if;
  if not exists (select 1 from pg_policies where schemaname = 'public' and tablename = 'docs' and policyname = 'chats_read') then
    raise exception 'עצירה: כלל הקריאה chats_read לא נמצא. שום דבר לא שונה.';
  end if;
  if (select qual from pg_policies where schemaname = 'public' and tablename = 'docs' and policyname = 'chats_read')
       not in ('((collection = ''chats''::text) AND hdm_pair_has(id, hdm_me()))',
               '((collection = ''chats''::text) AND hdm_pair_has(id, hdm_me()) AND hdm_my_can_chat())') then
    raise exception 'עצירה: כלל הקריאה chats_read שונה ממה שצפוי. שום דבר לא שונה.';
  end if;
end $$;

-- ---- תמונת מצב לפני ----
create temp table hdm_ft_plans on commit drop as
  select plan, (to_jsonb(p) - case when plan = 'free' then 'can_target' else '' end) as row_json from public.hdm_plans p;
create temp table hdm_ft_snap on commit drop as select
  (select md5(coalesce(string_agg(to_jsonb(s)::text, ',' order by s.profile_id), '')) from public.hdm_subscriptions s) as subs,
  (select md5(coalesce(string_agg(collection || '|' || id || '|' || data::text, ',' order by collection, id), '')) from public.docs) as docs,
  (select count(*) from auth.users) as users,
  (select md5(coalesce(string_agg(policyname || '|' || cmd || '|' || coalesce(qual, '') || '|' || coalesce(with_check, ''), ',' order by tablename, policyname), ''))
     from pg_policies where schemaname = 'public' and not (tablename = 'docs' and policyname = 'chats_read')) as other_policies,
  (select string_agg(profile_id || '=' || public.hdm_plan_of(profile_id), ',' order by profile_id) from public.hdm_subscriptions) as plan_of;

-- ---- 1. 🎯 במסלול חינם ----
update public.hdm_plans set can_target = true where plan = 'free' and can_target = false;

-- ---- 2. קריאת שיחות רק במסלול שכולל צ'אט ----
-- פונקציית עזר לכלל ההרשאה: מחזירה רק כן/לא למשתמש המחובר עצמו (כמו hdm_me). בלי פרמטר — אי אפשר לבדוק מישהו אחר.
create or replace function public.hdm_my_can_chat()
returns boolean language sql stable security definer set search_path = '' as $$
  select coalesce((public.hdm_plan_row(public.hdm_me())).can_chat, false)
$$;
revoke all on function public.hdm_my_can_chat() from public, anon;
grant execute on function public.hdm_my_can_chat() to authenticated;
drop policy chats_read on public.docs;
create policy chats_read on public.docs for select to authenticated
  using (collection = 'chats' and public.hdm_pair_has(id, public.hdm_me()) and public.hdm_my_can_chat());

-- ---- בדיקות אחרי (נכשל = הכול מתבטל) ----
do $$
declare b hdm_ft_snap%rowtype;
begin
  select * into b from hdm_ft_snap;
  if not (select can_target and not can_chat from public.hdm_plans where plan = 'free') then
    raise exception 'עצירה: free לא במצב הנדרש (🎯 פתוח, צ''אט סגור). שום דבר לא נשמר.';
  end if;
  if exists (select 1 from public.hdm_plans p full join hdm_ft_plans o using (plan)
              where o.plan is null or p.plan is null
                 or (to_jsonb(p) - case when p.plan = 'free' then 'can_target' else '' end) is distinct from o.row_json) then
    raise exception 'עצירה: מסלול, מחיר או הטבה אחרת השתנו. שום דבר לא נשמר.';
  end if;
  if b.subs is distinct from (select md5(coalesce(string_agg(to_jsonb(s)::text, ',' order by s.profile_id), '')) from public.hdm_subscriptions s) then
    raise exception 'עצירה: טבלת המנויים השתנתה. שום דבר לא נשמר.';
  end if;
  if b.plan_of is distinct from (select string_agg(profile_id || '=' || public.hdm_plan_of(profile_id), ',' order by profile_id) from public.hdm_subscriptions) then
    raise exception 'עצירה: המסלול בפועל של מנוי כלשהו השתנה. שום דבר לא נשמר.';
  end if;
  if b.docs is distinct from (select md5(coalesce(string_agg(collection || '|' || id || '|' || data::text, ',' order by collection, id), '')) from public.docs) then
    raise exception 'עצירה: נתוני משתמשים / שיחות השתנו. שום דבר לא נשמר.';
  end if;
  if b.users <> (select count(*) from auth.users) then raise exception 'עצירה: מספר המשתמשים השתנה. שום דבר לא נשמר.'; end if;
  if b.other_policies is distinct from (select md5(coalesce(string_agg(policyname || '|' || cmd || '|' || coalesce(qual, '') || '|' || coalesce(with_check, ''), ',' order by tablename, policyname), ''))
                                          from pg_policies where schemaname = 'public' and not (tablename = 'docs' and policyname = 'chats_read')) then
    raise exception 'עצירה: כלל הרשאה אחר השתנה. שום דבר לא נשמר.';
  end if;
end $$;
commit;

-- אימות (קריאה בלבד)
select plan as "מסלול", price_agorot as "מחיר (אגורות)", can_target as "🎯", can_chat as "צ'אט", monthly_new_chats as "שיחות בחודש"
  from public.hdm_plans order by sort_order;
```

**צפוי בסוף:** טבלה של 4 מסלולים — `free | 0 | t | f | 0`, `basic | 2990 | t | t | 5`, `plus | 4890 | t | t | (ריק)`, `vip | 7990 | t | t | (ריק)`.
אם מופיעה שגיאה שמתחילה ב-"עצירה:" — שום דבר לא שונה. לעצור ולהחזיר את ההודעה.

---

## שלב 3 — אימות (קריאה בלבד)

```sql
select
  (select string_agg(plan||':'||price_agorot||':'||can_target||':'||can_chat, ' | ' order by sort_order) from public.hdm_plans) as plans,
  (select qual from pg_policies where schemaname='public' and tablename='docs' and policyname='chats_read') as chats_read,
  has_function_privilege('authenticated', 'public.hdm_my_can_chat()', 'execute') as fn_granted,
  has_function_privilege('anon', 'public.hdm_my_can_chat()', 'execute')          as fn_anon,
  (select count(*) from public.hdm_subscriptions where source='manual' and plan='plus' and current_period_end is null and status='active') as manual_plus,
  (select count(*) from public.hdm_subscriptions where public.hdm_plan_of(profile_id) <> 'free') as paid_or_granted,
  (select md5(coalesce(string_agg(to_jsonb(s)::text, ',' order by s.profile_id), '')) from public.hdm_subscriptions s) as subs_md5,
  (select count(*) from auth.users) as users,
  (select count(*) from public.docs where collection='chats') as chats;
```

**צפוי:**
- `plans` = `free:0:true:false | basic:2990:true:true | plus:4890:true:true | vip:7990:true:true`
- `chats_read` = `((collection = 'chats'::text) AND hdm_pair_has(id, hdm_me()) AND hdm_my_can_chat())`
- `fn_granted` = `true`, `fn_anon` = `false`
- `manual_plus`, `paid_or_granted`, `subs_md5`, `chats` — **זהים לשלב 1**. (`users` יכול לעלות אם מישהו נרשם בינתיים — זה תקין.)

אחרי שהכול תואם: לכתוב ל-Claude "שלב 3 עבר" — Claude בודק מבחוץ (קריאה ציבורית בלבד). את PR #50 Claude ממזג (עדכון האפליקציה) **רק אחרי אישור מפורש של הבעלים**.

---

## ביטול (רק אם יש תקלה אחרי שלב 2)

מחזיר בדיוק את המצב הקודם: 🎯 נחסם שוב בחינם, וקריאת שיחות חוזרת להיות לכל המשתתפים. לא נוגע בנתונים.
סימוני 🎯 שמשתמשי חינם כבר שלחו בינתיים נשארים שמורים (לא נמחקים).

```sql
begin;
do $$ begin
  if to_regclass('public.hdm_release_marker') is null or to_regclass('public.hdm_staging_marker') is not null then
    raise exception 'עצירה: זה לא Production. שום דבר לא שונה.';
  end if;
end $$;
update public.hdm_plans set can_target = false where plan = 'free';
drop policy chats_read on public.docs;
create policy chats_read on public.docs for select to authenticated
  using (collection = 'chats' and public.hdm_pair_has(id, public.hdm_me()));
drop function public.hdm_my_can_chat();
do $$ begin
  if (select can_target or can_chat from public.hdm_plans where plan = 'free') then raise exception 'עצירה: הביטול לא נקלט.'; end if;
  if (select string_agg(plan||':'||price_agorot||':'||can_target||':'||can_chat, ' | ' order by sort_order) from public.hdm_plans)
     <> 'free:0:false:false | basic:2990:true:true | plus:4890:true:true | vip:7990:true:true' then
    raise exception 'עצירה: המסלולים לא במצב הצפוי.';
  end if;
end $$;
commit;
select qual from pg_policies where schemaname='public' and tablename='docs' and policyname='chats_read';
```
**צפוי:** `((collection = 'chats'::text) AND hdm_pair_has(id, hdm_me()))`.
אם האפליקציה כבר עודכנה (PR #50 מוזג), Claude מחזיר גם אותה לגרסה הקודמת (revert). היא עובדת תקין גם מול המסד הישן: משתמש חינם שלוחץ 🎯 מקבל הודעת "זמין מהמסלול הבסיסי".

---

## מה נבדק לפני כן
- 41/41 בדיקות התנהגות + 12/12 בדיקות הרצה על מסד מקומי שנבנה מקובצי ה-Production (כולל Plus ידני ללא הגבלת זמן, הרצה חוזרת, עצירה על כלל לא צפוי).
- בדיקות קיימות (41/41, 25/25) ובדיקות GitHub של PR #50 עברו.
