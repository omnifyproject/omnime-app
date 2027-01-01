-- Omnime Public Profiles & Banner Metadata (Supabase Postgres + Firebase Auth)
--
-- Purpose:
--   Stores lightweight text-only public profile metadata (`display_name`,
--   `avatar_url`, `banner_ref`, `bio`, `is_public`, `favorite_picks`).
--   Email & private watch data stay separate (Firestore `users/{uid}` stays owner-only).
--
-- Strict No-Image Policy:
--   Zero image blobs, zero base64/data: URLs, zero Supabase Storage buckets.
--   Custom banner images live in each developer's own Cloudflare R2 bucket via
--   `workers/media-worker/`, and only the short HTTPS URL (<= 512 chars) or
--   `preset:<key>` string is stored here.
--
-- Idempotent: safe to run multiple times in Supabase SQL Editor.

begin;

create table if not exists public.public_profiles (
  user_id text primary key check (
    char_length(user_id) between 1 and 128
    and user_id ~ '^[A-Za-z0-9_-]+$'
  ),
  display_name text not null check (
    char_length(display_name) between 1 and 40
  ),
  avatar_url text check (
    avatar_url is null
    or (
      char_length(avatar_url) <= 512
      and avatar_url like 'https://%'
      and avatar_url !~ '\s'
    )
  ),
  banner_ref text not null default 'preset:c_3' check (
    (banner_ref ~ '^preset:[a-z0-9_]{1,40}$')
    or (
      char_length(banner_ref) <= 512
      and banner_ref like 'https://%'
      and banner_ref !~ '\s'
    )
  ),
  banner_blocked boolean not null default false,
  bio text not null default '' check (char_length(bio) <= 160),
  is_public boolean not null default true,
  favorite_picks jsonb not null default '[]'::jsonb,
  updated_at timestamptz not null default now()
);

create index if not exists idx_public_profiles_public
  on public.public_profiles (updated_at desc)
  where is_public = true;

create or replace function public.validate_public_profile()
returns trigger
language plpgsql
set search_path = ''
as $$
declare
  item jsonb;
  k text;
  poster text;
  note_txt text;
  aid text;
  ttl text;
begin
  new.updated_at := now();

  -- Clients cannot self-unblock a moderated banner.
  if current_user in ('anon', 'authenticated') then
    if tg_op = 'INSERT' then
      new.banner_blocked := false;
    else
      new.banner_blocked := old.banner_blocked;
    end if;
  end if;

  if jsonb_typeof(new.favorite_picks) is distinct from 'array' then
    raise exception 'favorite_picks must be a JSON array' using errcode = '22023';
  end if;

  if jsonb_array_length(new.favorite_picks) > 3 then
    raise exception 'favorite_picks accepts at most 3 items' using errcode = '22023';
  end if;

  for item in select value from jsonb_array_elements(new.favorite_picks) loop
    if jsonb_typeof(item) is distinct from 'object' then
      raise exception 'favorite_picks item must be an object' using errcode = '22023';
    end if;

    for k in select jsonb_object_keys(item) loop
      if k not in ('anime_id', 'title', 'poster_url', 'note') then
        raise exception 'unexpected key in favorite_picks: %', k using errcode = '22023';
      end if;
    end loop;

    if jsonb_typeof(item->'anime_id') is distinct from 'string' then
      raise exception 'favorite_picks.anime_id must be a string' using errcode = '22023';
    end if;
    aid := item->>'anime_id';
    if char_length(aid) < 1 or char_length(aid) > 200 then
      raise exception 'favorite_picks.anime_id length out of bounds' using errcode = '22023';
    end if;

    if jsonb_typeof(item->'title') is distinct from 'string' then
      raise exception 'favorite_picks.title must be a string' using errcode = '22023';
    end if;
    ttl := item->>'title';
    if char_length(ttl) < 1 or char_length(ttl) > 200 then
      raise exception 'favorite_picks.title length out of bounds' using errcode = '22023';
    end if;

    if item ? 'poster_url' and jsonb_typeof(item->'poster_url') <> 'null' then
      if jsonb_typeof(item->'poster_url') is distinct from 'string' then
        raise exception 'favorite_picks.poster_url must be a string or null' using errcode = '22023';
      end if;
      poster := item->>'poster_url';
      if char_length(poster) > 512 or poster not like 'https://%' or poster ~ '\s' then
        raise exception 'favorite_picks.poster_url must be a short HTTPS URL' using errcode = '22023';
      end if;
    end if;

    if item ? 'note' and jsonb_typeof(item->'note') <> 'null' then
      if jsonb_typeof(item->'note') is distinct from 'string' then
        raise exception 'favorite_picks.note must be a string or null' using errcode = '22023';
      end if;
      note_txt := item->>'note';
      if char_length(note_txt) > 120 then
        raise exception 'favorite_picks.note exceeds 120 chars' using errcode = '22023';
      end if;
    end if;
  end loop;

  return new;
end;
$$;

drop trigger if exists trg_validate_public_profile on public.public_profiles;
create trigger trg_validate_public_profile
  before insert or update on public.public_profiles
  for each row execute function public.validate_public_profile();

revoke all on table public.public_profiles from public;
grant select, insert, update, delete on table public.public_profiles to anon, authenticated;

alter table public.public_profiles enable row level security;
alter table public.public_profiles force row level security;

-- Authenticated Firebase users can read public profiles and their own private profile.
drop policy if exists "public_profiles_select" on public.public_profiles;
create policy "public_profiles_select"
  on public.public_profiles
  for select
  to anon, authenticated
  using (
    coalesce(((select auth.jwt()) ->> 'iss'), '') like 'https://securetoken.google.com/%'
    and (
      is_public = true
      or coalesce(((select auth.jwt()) ->> 'sub'), '') = user_id
    )
  );

drop policy if exists "public_profiles_insert_owner" on public.public_profiles;
create policy "public_profiles_insert_owner"
  on public.public_profiles
  for insert
  to anon, authenticated
  with check (
    coalesce(((select auth.jwt()) ->> 'iss'), '') like 'https://securetoken.google.com/%'
    and coalesce(((select auth.jwt()) ->> 'sub'), '') = user_id
  );

drop policy if exists "public_profiles_update_owner" on public.public_profiles;
create policy "public_profiles_update_owner"
  on public.public_profiles
  for update
  to anon, authenticated
  using (
    coalesce(((select auth.jwt()) ->> 'iss'), '') like 'https://securetoken.google.com/%'
    and coalesce(((select auth.jwt()) ->> 'sub'), '') = user_id
  )
  with check (
    coalesce(((select auth.jwt()) ->> 'iss'), '') like 'https://securetoken.google.com/%'
    and coalesce(((select auth.jwt()) ->> 'sub'), '') = user_id
  );

drop policy if exists "public_profiles_delete_owner" on public.public_profiles;
create policy "public_profiles_delete_owner"
  on public.public_profiles
  for delete
  to anon, authenticated
  using (
    coalesce(((select auth.jwt()) ->> 'iss'), '') like 'https://securetoken.google.com/%'
    and coalesce(((select auth.jwt()) ->> 'sub'), '') = user_id
  );

commit;
