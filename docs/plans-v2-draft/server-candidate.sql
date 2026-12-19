-- DRAFT ONLY. Do not run against production. See README for activation checklist.
begin;
create schema if not exists hdm_plan_v2_private;
revoke all on schema hdm_plan_v2_private from public, anon, authenticated;
create table hdm_plan_v2_private.daily_likes (
  profile_id text not null,
  local_day date not null,
  used integer not null check (used between 1 and 20),
  primary key (profile_id, local_day)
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

  -- Existing likes are idempotent (including after the free quota is reached).
  -- Removal never restores quota; each newly inserted like counts.
  if pl.plan = 'free' and not exists (
    select 1 from public.docs where collection = 'interests' and id = me || '__' || p_target
  ) then
    insert into hdm_plan_v2_private.daily_likes as q (profile_id, local_day, used)
    values (me, day_il, 1)
    on conflict (profile_id, local_day) do update set used = q.used + 1
      where q.used < 20
    returning used into quota_used;
    if quota_used is null then
      raise exception 'HDM_LIKE_LIMIT' using errcode = 'P0001', hint = 'נוצלו 20 סימוני 🎯 להיום. המכסה מתחדשת בחצות.';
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
-- No price, checkout, subscription-record or payment changes.
update public.hdm_plans set can_chat = true, monthly_new_chats = null where plan in ('free','basic');
commit;
