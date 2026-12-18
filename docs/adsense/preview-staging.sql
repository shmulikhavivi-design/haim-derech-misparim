-- REVIEW ONLY — apply to verified Staging project only after it is active.
-- No live advertising. All settings default disabled. No account/profile info is shared externally.
begin;
create table if not exists public.hdm_ads_preview_settings (
 id integer primary key check(id=1),
 preview_enabled boolean not null default false
);
insert into public.hdm_ads_preview_settings(id) values(1) on conflict do nothing;
alter table public.hdm_ads_preview_settings enable row level security;
revoke all on public.hdm_ads_preview_settings from public,anon,authenticated;
grant select on public.hdm_ads_preview_settings to authenticated;
grant update(preview_enabled) on public.hdm_ads_preview_settings to authenticated;
create policy hdm_ads_preview_settings_read on public.hdm_ads_preview_settings for select to authenticated using ((select auth.uid()) is not null);
create policy hdm_ads_preview_settings_update on public.hdm_ads_preview_settings for update to authenticated using ((select public.hdm_am_i_admin()) is true) with check ((select public.hdm_am_i_admin()) is true);

create table if not exists public.hdm_ads_preview_consents (
 user_id uuid primary key references auth.users(id) on delete cascade,
 allowed boolean not null default false,
 version text not null check(version='preview-2026-12-19')
);
alter table public.hdm_ads_preview_consents enable row level security;
revoke all on public.hdm_ads_preview_consents from public,anon,authenticated;
grant select,insert,update on public.hdm_ads_preview_consents to authenticated;
create policy hdm_ads_consents_read on public.hdm_ads_preview_consents for select to authenticated using ((select auth.uid())=user_id);
create policy hdm_ads_consents_insert on public.hdm_ads_preview_consents for insert to authenticated with check ((select auth.uid())=user_id);
create policy hdm_ads_consents_update on public.hdm_ads_preview_consents for update to authenticated using ((select auth.uid())=user_id) with check ((select auth.uid())=user_id);

create function public.hdm_ads_preview_status() returns jsonb language sql stable security invoker set search_path='' as $$
 select jsonb_build_object('enabled',coalesce((select preview_enabled from public.hdm_ads_preview_settings where id=1),false),
 'consent',coalesce((select allowed from public.hdm_ads_preview_consents where user_id=(select auth.uid()) and version='preview-2026-12-19'),false))
 where (select auth.uid()) is not null;
$$;
create function public.hdm_ads_preview_consent(p_allowed boolean) returns boolean language plpgsql security invoker set search_path='' as $$
begin
 if auth.uid() is null or p_allowed is null then raise exception 'HDM_ADS_DENIED'; end if;
 insert into public.hdm_ads_preview_consents(user_id,allowed,version) values(auth.uid(),p_allowed,'preview-2026-12-19')
 on conflict(user_id) do update set allowed=excluded.allowed,version=excluded.version;
 return true;
end $$;
create function public.hdm_ads_preview_admin_set(p_enabled boolean) returns boolean language plpgsql security invoker set search_path='' as $$
begin
 if auth.uid() is null or public.hdm_am_i_admin() is distinct from true or p_enabled is null then raise exception 'HDM_NOT_ADMIN'; end if;
 update public.hdm_ads_preview_settings set preview_enabled=p_enabled where id=1;
 if not found then raise exception 'HDM_ADS_DENIED'; end if;
 return true;
end $$;
revoke all on function public.hdm_ads_preview_status(),public.hdm_ads_preview_consent(boolean),public.hdm_ads_preview_admin_set(boolean) from public,anon,authenticated;
grant execute on function public.hdm_ads_preview_status(),public.hdm_ads_preview_consent(boolean),public.hdm_ads_preview_admin_set(boolean) to authenticated;
commit;
