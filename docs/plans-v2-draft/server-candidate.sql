-- DRAFT ONLY. Do not run against production. See README for activation checklist.
begin;
create schema if not exists hdm_plan_v2_private;
revoke all on schema hdm_plan_v2_private from public, anon, authenticated;
create table if not exists hdm_plan_v2_private.daily_likes (
  profile_id text not null,
  local_day date not null,
  used integer not null check (used between 1 and 5),
  profile_collection text generated always as ('profiles'::text) stored,
  primary key (profile_id, local_day),
  foreign key (profile_collection, profile_id) references public.docs(collection,id) on delete cascade
);
alter table hdm_plan_v2_private.daily_likes enable row level security;
revoke all on table hdm_plan_v2_private.daily_likes from public, anon, authenticated;
-- Existing authenticated RPC, same signature and grants (no new public endpoint).
CREATE OR REPLACE FUNCTION public.hdm_send_target(p_target text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  me     text := public.hdm_require_me();
  pl     public.hdm_plans := public.hdm_plan_row(me);
  u text;
  day_il date := (statement_timestamp() at time zone 'Asia/Jerusalem')::date;
  quota_used integer;
  mutual boolean;
  chat   text := null;
begin
  -- Canonical lock order matches hdm_open_chat_internal; serializes quota + mutual match.
  foreach u in array array[least(me, p_target), greatest(me, p_target)] loop
    if u is not null then perform pg_advisory_xact_lock(hashtext('hdm_user:' || u)); end if;
  end loop;
  pl := public.hdm_plan_row(me);
  if not pl.can_target then perform public.hdm_plan_error('target'); end if;
  if p_target is null or p_target = me or not public.hdm_profile_exists(p_target)
     or public.hdm_is_age_blocked(p_target) or public.hdm_blocked_between(me, p_target) then
    raise exception 'HDM_NOT_AVAILABLE' using errcode = 'P0001', hint = 'לא ניתן לסמן את המשתמש הזה.';
  end if;

  -- Keep no history beyond the current day for an active free profile.
  if pl.plan = 'free' then
    delete from hdm_plan_v2_private.daily_likes where profile_id = me and local_day < day_il;
  end if;

  -- Existing likes are idempotent (including after the free quota is reached).
  -- Removal never restores quota; each newly inserted like counts.
  if pl.plan = 'free' and not exists (
    select 1 from public.docs where collection = 'interests' and id = me || '__' || p_target
  ) then
    insert into hdm_plan_v2_private.daily_likes as q (profile_id, local_day, used)
    values (me, day_il, 1)
    on conflict (profile_id, local_day) do update set used = q.used + 1
      where q.used < 5
    returning used into quota_used;
    if quota_used is null then
      raise exception 'HDM_LIKE_LIMIT' using errcode = 'P0001', hint = 'נוצלו 5 סימוני 🎯 להיום. המכסה מתחדשת בחצות.';
    end if;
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
revoke execute on function public.hdm_send_target(text) from public, anon;
grant execute on function public.hdm_send_target(text) to authenticated;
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
  -- Existing mutual likes may predate the new free-chat policy. Recheck
  -- profile availability before creating any new conversation.
  if p_me is null or p_other is null or p_me = p_other
     or not public.hdm_profile_exists(p_me) or not public.hdm_profile_exists(p_other)
     or public.hdm_is_age_blocked(p_me) or public.hdm_is_age_blocked(p_other)
     or public.hdm_profile_hidden(p_me) or public.hdm_profile_hidden(p_other) then
    raise exception 'HDM_NOT_AVAILABLE' using errcode = 'P0001';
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

revoke execute on function public.hdm_open_chat_internal(text,text) from public, anon, authenticated;
-- No price, checkout, subscription-record or payment changes.
update public.hdm_plans set can_chat = true, monthly_new_chats = null where plan in ('free','basic');
update public.hdm_plans set see_who_targeted=true where plan='basic';
CREATE OR REPLACE FUNCTION public.hdm_plan_error(p_feature text)
 RETURNS void LANGUAGE plpgsql SET search_path TO ''
AS $function$
begin
  raise exception 'HDM_PLAN_REQUIRED' using errcode = 'P0001',
    hint = case p_feature
      when 'rate' then 'האפשרות אינה כלולה במסלול הנוכחי.'
      when 'target' then 'האפשרות אינה כלולה במסלול הנוכחי.'
      when 'chat' then 'צ׳אט נפתח לאחר התאמה הדדית.'
      when 'who' then 'צפייה במי שסימן אותך 🎯 זמינה במסלול בסיסי ומעלה.'
      when 'extended' then 'הניתוח המורחב אינו כלול במסלול הנוכחי.'
      else 'הפעולה אינה כלולה במסלול הנוכחי.' end;
end $function$;
commit;
