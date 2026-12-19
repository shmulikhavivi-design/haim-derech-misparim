-- Approved 2026-12-19. Free: 5 outgoing likes/day (Israel time), unlimited mutual chats.
-- Basic: unlimited likes and mutual chats; see incoming likes. Existing prices unchanged.
create schema if not exists hdm_quota_private;
revoke all on schema hdm_quota_private from public, anon, authenticated;
create table if not exists hdm_quota_private.daily_targets (
  profile_id text not null references public.hdm_accounts(profile_id) on delete cascade,
  day date not null,
  used integer not null check(used between 1 and 5),
  primary key(profile_id,day)
);
alter table hdm_quota_private.daily_targets enable row level security;
revoke all on hdm_quota_private.daily_targets from public, anon, authenticated;
-- Seed existing likes sent today; duplicate sends do not consume quota.
insert into hdm_quota_private.daily_targets(profile_id,day,used)
select a.profile_id,(now() at time zone 'Asia/Jerusalem')::date,least(count(*),5)::integer
from public.docs d join public.hdm_accounts a on d.data->>'from'=a.profile_id
where d.collection='interests' and d.updated_at >= (date_trunc('day',now() at time zone 'Asia/Jerusalem') at time zone 'Asia/Jerusalem')
group by a.profile_id
on conflict(profile_id,day) do nothing;

create or replace function hdm_quota_private.consume_target(p_profile text,p_limited boolean)
returns void language plpgsql set search_path to '' as $fn$
declare v_used integer;
begin
  insert into hdm_quota_private.daily_targets as d(profile_id,day,used)
    values(p_profile,(now() at time zone 'Asia/Jerusalem')::date,1)
    on conflict(profile_id,day) do update set used=d.used+1 where d.used<5
    returning used into v_used;
  if p_limited and v_used is null then
    raise exception 'HDM_TARGET_DAILY_LIMIT' using errcode='P0001',
      hint='נוצלו 5 הלייקים להיום. המכסה מתחדשת בחצות לפי שעון ישראל.';
  end if;
end $fn$;
revoke all on function hdm_quota_private.consume_target(text,boolean) from public,anon,authenticated;

-- Self-test using one existing account only within a rolled-back subtransaction.
-- No likes, messages, emails, profiles, or subscriptions are created by this test.
do $test$
declare v_profile text; i int; blocked boolean := false; v_used int;
begin
  select profile_id into v_profile from public.hdm_accounts limit 1;
  if v_profile is not null then
    begin
      delete from hdm_quota_private.daily_targets where profile_id=v_profile and day=(now() at time zone 'Asia/Jerusalem')::date;
      for i in 1..5 loop perform hdm_quota_private.consume_target(v_profile,true); end loop;
      begin perform hdm_quota_private.consume_target(v_profile,true);
      exception when sqlstate 'P0001' then
        if sqlerrm <> 'HDM_TARGET_DAILY_LIMIT' then raise; end if;
        blocked := true;
      end;
      if not blocked then raise exception 'Quota test: sixth free like was not rejected'; end if;
      perform hdm_quota_private.consume_target(v_profile,false);
      select used into v_used from hdm_quota_private.daily_targets where profile_id=v_profile and day=(now() at time zone 'Asia/Jerusalem')::date;
      if v_used <> 5 then raise exception 'Quota test: wrong stored count'; end if;
      raise exception 'rollback quota test' using errcode='ZX001';
    exception when sqlstate 'ZX001' then null;
    end;
  end if;
end $test$;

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

  -- Serializes repeated/concurrent likes per sender, independent of chat locks.
  perform pg_advisory_xact_lock(hashtextextended('hdm_daily_target:' || me, 0));
  pl := public.hdm_plan_row(me);
  if not public.hdm_has_interest(me, p_target) then
    perform hdm_quota_private.consume_target(me, pl.plan = 'free');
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

CREATE OR REPLACE FUNCTION public.hdm_my_entitlements()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  me   text := public.hdm_require_me();
  pl   public.hdm_plans := public.hdm_plan_row(me);
  s    public.hdm_subscriptions%rowtype;
  used int := 0;
  st   text := 'none';
begin
  select * into s from public.hdm_subscriptions where profile_id = me;
  if s.profile_id is not null then
    used := public.hdm_chats_used(me);
    st := case when pl.plan = 'free' then 'expired' else s.status end;
  end if;
  return jsonb_build_object(
    'profileId',        me,
    'plan',             pl.plan,
    'planName',         pl.name_he,
    'priceAgorot',      pl.price_agorot,
    'status',           st,
    'periodEnd',        case when pl.plan = 'free' then null else s.current_period_end end,
    'periodReset',      case when s.profile_id is null or pl.plan = 'free' then null
                             else public.hdm_period_start(s.period_anchor) + interval '1 month' end,
    'canRate',          pl.can_rate,
    'ratingDetails',    pl.rating_details,
    'canTarget',        pl.can_target,
    'canChat',          pl.can_chat,
    'seeWhoTargeted',   pl.see_who_targeted,
    'extendedAnalysis', pl.extended_analysis,
    'limorDiscountPct', pl.limor_discount_pct,
    'chatsLimit',       pl.monthly_new_chats,
    'chatsUsed',        used,
    'dailyTargetsLimit', case when pl.plan = 'free' then 5 else null end,
    'dailyTargetsLeft', case when pl.plan = 'free' then greatest(0, 5 - coalesce((select d.used from hdm_quota_private.daily_targets d where d.profile_id=me and d.day=(now() at time zone 'Asia/Jerusalem')::date),0)) else null end,
    'chatsLeft',        case when pl.monthly_new_chats is null then null else greatest(pl.monthly_new_chats - used, 0) end);
end $function$;

CREATE OR REPLACE FUNCTION public.hdm_remove_target(p_target text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare me text := public.hdm_require_me();
begin
  perform pg_advisory_xact_lock(hashtextextended('hdm_daily_target:' || me, 0));
  if exists (select 1 from public.docs where collection = 'chats' and id = public.hdm_pair_id(me, p_target)) then
    return false;
  end if;
  delete from public.docs where collection = 'interests' and id = me || '__' || p_target;
  return found;
end $function$;

-- Preserve existing RPC ACLs; enforce explicit access.
revoke all on function public.hdm_send_target(text),public.hdm_my_entitlements() from public,anon;
grant execute on function public.hdm_send_target(text),public.hdm_my_entitlements() to authenticated;
update public.hdm_plans set can_chat=true, monthly_new_chats=null where plan in ('free','basic');
update public.hdm_plans set see_who_targeted=true where plan='basic';
-- Unlock existing mutual likes, only where both profiles are currently eligible and not blocked.
do $restore$
declare pair record;
begin
  for pair in
    select d.data->>'from' a,d.data->>'to' b from public.docs d
    join public.hdm_accounts ua on ua.profile_id=d.data->>'from'
    join public.hdm_accounts ub on ub.profile_id=d.data->>'to'
    where d.collection='interests' and d.data->>'from'<d.data->>'to'
      and public.hdm_has_interest(d.data->>'to',d.data->>'from')
      and not public.hdm_blocked_between(d.data->>'from',d.data->>'to')
      and not public.hdm_is_age_blocked(d.data->>'from') and not public.hdm_is_age_blocked(d.data->>'to')
      and not public.hdm_profile_hidden(d.data->>'from') and not public.hdm_profile_hidden(d.data->>'to')
      and public.hdm_profile_exists(d.data->>'from') and public.hdm_profile_exists(d.data->>'to')
      and not exists(select 1 from public.docs c where c.collection='chats' and c.id=public.hdm_pair_id(d.data->>'from',d.data->>'to'))
  loop
    perform public.hdm_open_chat_internal(pair.a,pair.b);
  end loop;
end $restore$;
-- Refresh PostgREST schema cache.
notify pgrst,'reload schema';