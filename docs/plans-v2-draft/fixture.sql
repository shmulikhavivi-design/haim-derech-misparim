-- Disposable standalone fixture. No hosted Supabase access or real users.
create role anon nologin;
create role authenticated nologin;
create table public.docs(collection text not null,id text not null,data jsonb not null,updated_at timestamptz default now(),primary key(collection,id));
create table public.hdm_plans(plan text primary key,name_he text,price_agorot int,sort_order int,can_chat bool,can_rate bool,can_target bool,rating_details bool,see_who_targeted bool,extended_analysis text,monthly_new_chats int,limor_discount_pct int);
insert into public.hdm_plans values ('free','Free',0,1,false,true,true,false,false,'none',0,0),('basic','Basic',2990,2,true,true,true,false,false,'none',5,0),('plus','Plus',4890,3,true,true,true,true,true,'none',null,0),('vip','VIP',7990,4,true,true,true,true,true,'after_my_target',null,30);
create table public.hdm_subscriptions(profile_id text primary key,plan text,status text,current_period_end timestamptz);
create table public.hdm_chat_openings(profile_id text,pair_id text,plan text,opened_at timestamptz default now(),primary key(profile_id,pair_id));
create table public.hdm_profile_private(profile_id text primary key,age_blocked bool);
create table public.hdm_hidden_profiles(profile_id text primary key);
-- Fixture identity emulates an authenticated profile. Not a test of actual Supabase Auth.
create function public.hdm_me() returns text language sql stable as $$select nullif(current_setting('hdm.test_profile',true),'')$$;
create function public.hdm_require_me() returns text language plpgsql stable as $$begin if public.hdm_me() is null then raise exception 'HDM_NOT_SIGNED_IN';end if; return public.hdm_me();end$$;
create function public.hdm_normalize_profile(text,jsonb) returns jsonb language sql as $$select $2$$;
create function public.hdm_chats_used(text) returns int language sql stable as $$select count(*)::int from public.hdm_chat_openings where profile_id=$1$$;
CREATE OR REPLACE FUNCTION public.hdm_pair_id(a text, b text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
  select case when a < b then a || '__' || b else b || '__' || a end
$function$;

CREATE OR REPLACE FUNCTION public.hdm_pair_has(p_pair text, p text)
 RETURNS boolean
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
  select p is not null and p <> ''
     and split_part(p_pair, '__', 3) = ''
     and (split_part(p_pair, '__', 1) = p or split_part(p_pair, '__', 2) = p)
$function$;

CREATE OR REPLACE FUNCTION public.hdm_doc(p_col text, p_id text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select d.data from public.docs d where d.collection = p_col and d.id = p_id and pg_trigger_depth() > 0
$function$;

CREATE OR REPLACE FUNCTION public.hdm_profile_exists(p text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select exists (select 1 from public.docs d where d.collection = 'profiles' and d.id = p)
$function$;

CREATE OR REPLACE FUNCTION public.hdm_is_age_blocked(p text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select coalesce((select pp.age_blocked from public.hdm_profile_private pp where pp.profile_id = p), false)
$function$;

CREATE OR REPLACE FUNCTION public.hdm_profile_hidden(p text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select exists (select 1 from public.hdm_hidden_profiles h where h.profile_id = p)
$function$;

CREATE OR REPLACE FUNCTION public.hdm_blocked_between(a text, b text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select exists (select 1 from public.docs d where d.collection = 'blocks' and d.id in (a || '__' || b, b || '__' || a))
$function$;

CREATE OR REPLACE FUNCTION public.hdm_has_interest(p_from text, p_to text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select exists (select 1 from public.docs d where d.collection = 'interests' and d.id = p_from || '__' || p_to)
$function$;

CREATE OR REPLACE FUNCTION public.hdm_is_mutual(a text, b text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select public.hdm_has_interest(a, b) and public.hdm_has_interest(b, a)
$function$;

CREATE OR REPLACE FUNCTION public.hdm_plan_of(p text)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select coalesce((
    select s.plan from public.hdm_subscriptions s
     where s.profile_id = p
       and s.status in ('active', 'canceled', 'past_due')
       and (s.current_period_end is null or s.current_period_end > now())
  ), 'free')
$function$;

CREATE OR REPLACE FUNCTION public.hdm_plan_row(p text)
 RETURNS hdm_plans
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select pl.* from public.hdm_plans pl where pl.plan = public.hdm_plan_of(p)
$function$;

CREATE OR REPLACE FUNCTION public.hdm_plan_error(p_feature text)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
begin
  raise exception 'HDM_PLAN_REQUIRED' using errcode = 'P0001',
    hint = case p_feature
      when 'rate'     then 'דירוג התאמה זמין מהמסלול הבסיסי ומעלה.'
      when 'target'   then 'סימון 🎯 זמין מהמסלול הבסיסי ומעלה.'
      when 'chat'     then 'שיחות זמינות מהמסלול הבסיסי ומעלה.'
      when 'who'      then 'צפייה במי שסימן אותך 🎯 זמינה במסלול פלוס ומעלה.'
      when 'extended' then 'ניתוח נומרולוגי מורחב זמין במסלול פלוס ומעלה.'
      else 'הפעולה אינה כלולה במסלול הנוכחי.' end;
end $function$;

CREATE OR REPLACE FUNCTION public.hdm_my_can_chat()
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$ select coalesce((public.hdm_plan_row(public.hdm_me())).can_chat,false) $function$;

CREATE OR REPLACE FUNCTION public.hdm_check_chat_write(p_id text, p_old jsonb, p_new jsonb, p_me text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  old_msgs jsonb := case when jsonb_typeof(p_old->'messages') = 'array' then p_old->'messages' else '[]'::jsonb end;
  new_msgs jsonb := case when jsonb_typeof(p_new->'messages') = 'array' then p_new->'messages' else null end;
  n_old int; n_new int; i int;
  m jsonb;
  other text;
begin
  if pg_trigger_depth() = 0 then raise exception 'HDM_INTERNAL_ONLY' using errcode = 'P0001'; end if;
  if new_msgs is null then
    -- שינוי שלא נוגע בהודעות (למשל updatedAt): נשמרים רק הנתונים הקיימים
    return p_old || jsonb_build_object('updatedAt', (extract(epoch from now()) * 1000)::bigint);
  end if;
  n_old := jsonb_array_length(old_msgs);
  n_new := jsonb_array_length(new_msgs);
  if n_new < n_old then
    raise exception 'HDM_CHAT_HISTORY_LOCKED' using errcode = 'P0001', hint = 'אי אפשר למחוק הודעות קיימות.';
  end if;
  for i in 0 .. n_old - 1 loop
    if new_msgs->i is distinct from old_msgs->i then
      raise exception 'HDM_CHAT_HISTORY_LOCKED' using errcode = 'P0001', hint = 'אי אפשר לשנות הודעות קיימות.';
    end if;
  end loop;
  if n_new > n_old then
    other := case when split_part(p_id, '__', 1) = p_me then split_part(p_id, '__', 2) else split_part(p_id, '__', 1) end;
    if public.hdm_blocked_between(p_me, other) then
      raise exception 'HDM_NOT_AVAILABLE' using errcode = 'P0001', hint = 'לא ניתן לשלוח הודעה למשתמש הזה.';
    end if;
    if not (public.hdm_plan_row(p_me)).can_chat then
      raise exception 'HDM_PLAN_INACTIVE' using errcode = 'P0001',
        hint = 'שליחת הודעות זמינה למנויים פעילים. השיחה שמורה.';
    end if;
    if n_new - n_old > 20 then
      raise exception 'HDM_TOO_MANY_MESSAGES' using errcode = 'P0001', hint = 'יותר מדי הודעות בבת אחת.';
    end if;
    for i in n_old .. n_new - 1 loop
      m := new_msgs->i;
      if jsonb_typeof(m) <> 'object' or (m->>'senderId') is distinct from p_me then
        raise exception 'HDM_SENDER_MISMATCH' using errcode = 'P0001', hint = 'אפשר לשלוח הודעות רק בשמך.';
      end if;
      if jsonb_typeof(m->'text') <> 'string' or length(m->>'text') = 0 or length(m->>'text') > 2000 then
        raise exception 'HDM_MESSAGE_INVALID' using errcode = 'P0001', hint = 'הודעה ריקה או ארוכה מדי.';
      end if;
    end loop;
  end if;
  -- המשתתפים, יוצר השיחה ותאריך הפתיחה נשמרים מהשרת בלבד
  return p_old || jsonb_build_object('messages', new_msgs, 'updatedAt', (extract(epoch from now()) * 1000)::bigint);
end $function$;

CREATE OR REPLACE FUNCTION public.hdm_docs_guard()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare
  trusted boolean := current_user not in ('anon', 'authenticated');
  me      text;
  old_data jsonb;
begin
  if tg_op = 'UPDATE' and new.id is distinct from old.id or tg_op = 'UPDATE' and new.collection is distinct from old.collection then
    raise exception 'HDM_READONLY_KEY' using errcode = 'P0001';
  end if;
  new.updated_at := now();

  if new.collection = 'profiles' then
    new.data := public.hdm_normalize_profile(new.id, new.data);
    return new;
  end if;

  if trusted then
    return new;
  end if;
  me := public.hdm_require_me();

  if tg_op = 'UPDATE' then
    old_data := old.data;
  else
    old_data := public.hdm_doc(new.collection, new.id);   -- upsert: ייתכן שהמסמך כבר קיים
  end if;

  if new.collection = 'chats' then
    if old_data is null then
      raise exception 'HDM_CHAT_NOT_OPEN' using errcode = 'P0001',
        hint = 'שיחה נפתחת רק אחרי 🎯 הדדי (דרך hdm_send_target / hdm_open_chat).';
    end if;
    new.data := public.hdm_check_chat_write(new.id, old_data, new.data, me);
    return new;
  end if;

  if new.collection = 'blocks' then
    if split_part(new.id, '__', 2) = '' or split_part(new.id, '__', 2) = me
       or not public.hdm_profile_exists(split_part(new.id, '__', 2)) then
      raise exception 'HDM_INVALID_TARGET' using errcode = 'P0001';
    end if;
    new.data := jsonb_build_object('by', me, 'target', split_part(new.id, '__', 2),
                                   'ts', (extract(epoch from now()) * 1000)::bigint);
    return new;
  end if;

  if new.collection = 'reports' then
    if old_data is not null then
      raise exception 'HDM_READONLY' using errcode = 'P0001';
    end if;
    new.data := jsonb_build_object(
      'by', me,
      'target', left(coalesce(new.data->>'target', ''), 64),
      'reason', left(coalesce(new.data->>'reason', ''), 100),
      'details', left(coalesce(new.data->>'details', ''), 500),
      'context', left(coalesce(new.data->>'context', ''), 100),
      'ts', (extract(epoch from now()) * 1000)::bigint,
      'status', 'new');
    return new;
  end if;

  if new.collection = 'chatReads' then
    new.data := jsonb_build_object('lastRead', new.data->'lastRead');
    return new;
  end if;

  return new;
end $function$;

CREATE OR REPLACE FUNCTION public.hdm_block_hidden_target()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if new.collection = 'interests' and public.hdm_profile_hidden(split_part(new.id, '__', 2)) then
    raise exception 'HDM_TARGET_UNAVAILABLE' using errcode = 'P0001', hint = 'הפרופיל הזה לא זמין.';
  end if;
  return new;
end $function$;

CREATE OR REPLACE FUNCTION public.hdm_open_chat_internal(p_me text, p_other text)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  pair  text := public.hdm_pair_id(p_me, p_other);
  u     text;
  pl    public.hdm_plans;
begin
  -- נעילה לפי סדר קבוע (מונע עקיפת מכסה בשתי בקשות במקביל)
  foreach u in array array[least(p_me, p_other), greatest(p_me, p_other)] loop
    perform pg_advisory_xact_lock(hashtext('hdm_user:' || u));
  end loop;

  if exists (select 1 from public.docs where collection = 'chats' and id = pair) then
    return 'exists';
  end if;
  if not public.hdm_is_mutual(p_me, p_other) then
    raise exception 'HDM_NOT_MUTUAL' using errcode = 'P0001', hint = 'שיחה נפתחת רק אחרי 🎯 הדדי.';
  end if;
  if public.hdm_blocked_between(p_me, p_other) then
    raise exception 'HDM_NOT_AVAILABLE' using errcode = 'P0001', hint = 'לא ניתן לפתוח שיחה עם המשתמש הזה.';
  end if;

  foreach u in array array[p_me, p_other] loop
    continue when exists (select 1 from public.hdm_chat_openings o where o.profile_id = u and o.pair_id = pair);
    pl := public.hdm_plan_row(u);
    if not pl.can_chat then
      if u = p_me then perform public.hdm_plan_error('chat'); end if;
      raise exception 'HDM_OTHER_UNAVAILABLE' using errcode = 'P0001',
        hint = 'השיחה תיפתח כשהצד השני יוכל לפתוח שיחות.';
    end if;
    if pl.monthly_new_chats is not null and public.hdm_chats_used(u) >= pl.monthly_new_chats then
      if u = p_me then
        raise exception 'HDM_CHAT_LIMIT' using errcode = 'P0001',
          hint = 'נוצלו כל השיחות החדשות לחודש החיוב הנוכחי.';
      end if;
      raise exception 'HDM_OTHER_UNAVAILABLE' using errcode = 'P0001',
        hint = 'השיחה תיפתח כשהצד השני יוכל לפתוח שיחות.';
    end if;
  end loop;

  foreach u in array array[p_me, p_other] loop
    insert into public.hdm_chat_openings (profile_id, pair_id, plan)
    values (u, pair, public.hdm_plan_of(u))
    on conflict (profile_id, pair_id) do nothing;
  end loop;
  insert into public.docs (collection, id, data) values
    ('matches', pair, jsonb_build_object('users', jsonb_build_array(least(p_me, p_other), greatest(p_me, p_other)),
                                         'ts', (extract(epoch from now()) * 1000)::bigint))
  on conflict (collection, id) do nothing;
  insert into public.docs (collection, id, data) values
    ('chats', pair, jsonb_build_object('participants', jsonb_build_array(least(p_me, p_other), greatest(p_me, p_other)),
                                       'createdBy', p_me, 'createdAt', (extract(epoch from now()) * 1000)::bigint,
                                       'messages', '[]'::jsonb))
  on conflict (collection, id) do nothing;
  return 'opened';
end $function$;

CREATE OR REPLACE FUNCTION public.hdm_open_chat(p_target text)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare me text := public.hdm_require_me();
begin
  return public.hdm_open_chat_internal(me, p_target);
end $function$;

CREATE OR REPLACE FUNCTION public.hdm_remove_target(p_target text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare me text := public.hdm_require_me();
begin
  if exists (select 1 from public.docs where collection = 'chats' and id = public.hdm_pair_id(me, p_target)) then
    return false;
  end if;
  delete from public.docs where collection = 'interests' and id = me || '__' || p_target;
  return found;
end $function$;

CREATE OR REPLACE FUNCTION public.hdm_send_target(p_target text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  me     text := public.hdm_require_me();
  pl     public.hdm_plans := public.hdm_plan_row(me);
  mutual boolean;
  chat   text := null;
begin
  if not pl.can_target then perform public.hdm_plan_error('target'); end if;
  if p_target is null or p_target = me or not public.hdm_profile_exists(p_target)
     or public.hdm_is_age_blocked(p_target) or public.hdm_blocked_between(me, p_target) then
    raise exception 'HDM_NOT_AVAILABLE' using errcode = 'P0001', hint = 'לא ניתן לסמן את המשתמש הזה.';
  end if;

  insert into public.docs (collection, id, data)
  values ('interests', me || '__' || p_target,
          jsonb_build_object('from', me, 'to', p_target, 'ts', (extract(epoch from now()) * 1000)::bigint))
  on conflict (collection, id) do nothing;

  mutual := public.hdm_has_interest(p_target, me);
  if mutual then
    begin
      chat := public.hdm_open_chat_internal(me, p_target);
    exception when sqlstate 'P0001' then
      chat := case sqlerrm when 'HDM_CHAT_LIMIT' then 'my_limit'
                           when 'HDM_OTHER_UNAVAILABLE' then 'other_unavailable'
                           else lower(sqlerrm) end;
    end;
  end if;

  return jsonb_build_object(
    'targeted', true,
    'mutual', mutual,
    'chat', chat,                     -- opened / exists / my_limit / other_unavailable / null
    'extendedAnalysis', case pl.extended_analysis
                          when 'after_my_target' then true
                          when 'after_mutual' then mutual
                          else false end);
end $function$;

-- Relevant policies mirror production read-only inspection; other collections omitted.
alter table public.docs enable row level security;
grant select,insert,update,delete on public.docs to authenticated;
create policy chats_read on public.docs for select to authenticated using (collection='chats' and hdm_pair_has(id,hdm_me()) and hdm_my_can_chat());
create policy chats_insert on public.docs for insert to authenticated with check (collection='chats' and hdm_pair_has(id,hdm_me()));
create policy chats_update on public.docs for update to authenticated using (collection='chats' and hdm_pair_has(id,hdm_me()));
create trigger hdm_docs_guard before insert or update on public.docs for each row execute function public.hdm_docs_guard();
create trigger hdm_block_hidden_target before insert on public.docs for each row when (new.collection='interests') execute function public.hdm_block_hidden_target();
revoke execute on function public.hdm_send_target(text),public.hdm_open_chat(text),public.hdm_open_chat_internal(text,text),public.hdm_remove_target(text) from public,anon,authenticated;
grant execute on function public.hdm_send_target(text),public.hdm_open_chat(text),public.hdm_remove_target(text) to authenticated;

CREATE OR REPLACE FUNCTION public.hdm_who_targeted_me()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  me text := public.hdm_require_me();
  r  jsonb;
begin
  if not (public.hdm_plan_row(me)).see_who_targeted then perform public.hdm_plan_error('who'); end if;
  select coalesce(jsonb_agg(jsonb_build_object('id', d.data->>'from', 'ts', d.data->'ts') order by d.data->>'ts' desc), '[]'::jsonb)
    into r
    from public.docs d
   where d.collection = 'interests' and d.data->>'to' = me
     and not public.hdm_blocked_between(me, d.data->>'from')
     and not public.hdm_is_age_blocked(d.data->>'from');
  return r;
end $function$
;
revoke execute on function public.hdm_who_targeted_me() from public,anon;
grant execute on function public.hdm_who_targeted_me() to authenticated;
