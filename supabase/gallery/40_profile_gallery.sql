-- Staging-first: do not apply to production until reviewed and approved.
-- Two optional gallery images per existing profile; existing primary photo remains in docs.
begin;
create table if not exists public.hdm_profile_gallery (
  collection text not null default 'profiles' check (collection = 'profiles'),
  profile_id text not null,
  slot smallint not null check (slot between 1 and 2),
  photo text not null check (
    length(photo) between 30 and 262144
    and photo ~ '^data:image/jpeg;base64,[A-Za-z0-9+/]+={0,2}$'
  ),
  updated_at timestamptz not null default now(),
  primary key (profile_id, slot),
  foreign key (collection, profile_id) references public.docs(collection, id) on delete cascade
);
alter table public.hdm_profile_gallery enable row level security;
revoke all on public.hdm_profile_gallery from public, anon, authenticated;
grant select, insert, update, delete on public.hdm_profile_gallery to authenticated;
-- A visible existing profile is required by the same docs RLS that protects primary photos.
-- Also exclude profiles that the viewer has blocked, even when docs policy permits reading them.
drop policy if exists hdm_gallery_read on public.hdm_profile_gallery;
create policy hdm_gallery_read on public.hdm_profile_gallery for select to authenticated
using (
  public.hdm_me() is not null
  and exists (select 1 from public.docs d
              where d.collection = 'profiles' and d.id = hdm_profile_gallery.profile_id
                and coalesce(d.data->>'ageBlocked', '') <> 'true')
  and not exists (select 1 from public.docs b
                  where b.collection = 'blocks'
                    and b.id = public.hdm_me() || '__' || hdm_profile_gallery.profile_id)
);
drop policy if exists hdm_gallery_insert on public.hdm_profile_gallery;
create policy hdm_gallery_insert on public.hdm_profile_gallery for insert to authenticated
with check (profile_id = public.hdm_me() and exists (
 select 1 from public.docs d where d.collection='profiles' and d.id=hdm_profile_gallery.profile_id
 and coalesce(d.data->>'ageBlocked','') <> 'true'));
drop policy if exists hdm_gallery_update on public.hdm_profile_gallery;
create policy hdm_gallery_update on public.hdm_profile_gallery for update to authenticated
using (profile_id = public.hdm_me())
with check (profile_id = public.hdm_me() and exists (
 select 1 from public.docs d where d.collection='profiles' and d.id=hdm_profile_gallery.profile_id
 and coalesce(d.data->>'ageBlocked','') <> 'true'));
drop policy if exists hdm_gallery_delete on public.hdm_profile_gallery;
create policy hdm_gallery_delete on public.hdm_profile_gallery for delete to authenticated
using (profile_id = public.hdm_me());
commit;
