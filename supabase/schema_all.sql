-- Omnime Supabase Schema (Postgres 15+ + Firebase Third-Party Auth)
-- 1. Add Firebase provider under Authentication -> Third-Party Auth.
-- 2. Replace 'your-firebase-project-id' below and execute once in SQL Editor.
-- 3. Optional R2 media host: update public.app_media_config.allowed_media_hosts.

begin;

-- 1. Runtime config tables (owner/service_role writable only)
create table if not exists public.app_auth_config (
  id smallint primary key default 1 check (id = 1),
  firebase_project_id text not null
    check (
      char_length(firebase_project_id) between 4 and 64
      and firebase_project_id ~ '^[a-z0-9][a-z0-9-]*[a-z0-9]$'
    )
    constraint replace_your_firebase_project_id
    check (firebase_project_id <> 'your-firebase-project-id'),
  legacy_import_until timestamptz
);

-- WAJIB: ganti 'your-firebase-project-id' dengan Firebase Project ID Anda.
insert into public.app_auth_config (id, firebase_project_id, legacy_import_until)
values (1, 'your-firebase-project-id', null)
on conflict (id) do nothing;

alter table public.app_auth_config enable row level security;
revoke all on table public.app_auth_config from public, anon, authenticated;

create table if not exists public.app_media_config (
  id smallint primary key default 1 check (id = 1),
  allowed_media_hosts text[] not null default '{}'
);

insert into public.app_media_config (id, allowed_media_hosts)
values (1, '{}')
on conflict (id) do nothing;

alter table public.app_media_config enable row level security;
revoke all on table public.app_media_config from public, anon, authenticated;

-- 2. Auth helpers
create or replace function public._firebase_issuer()
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select 'https://securetoken.google.com/' || c.firebase_project_id
  from public.app_auth_config c
  where c.id = 1
$$;

revoke all on function public._firebase_issuer() from public;
grant execute on function public._firebase_issuer() to anon, authenticated;

create or replace function public.require_watch_identity(p_uid text)
returns void
language plpgsql
stable
set search_path = ''
as $$
declare
  v_iss text := public._firebase_issuer();
begin
  if p_uid is null
     or p_uid = ''
     or v_iss is null
     or (auth.jwt() ->> 'sub') is distinct from p_uid
     or coalesce(auth.jwt() ->> 'iss', '') <> v_iss
     or coalesce(auth.jwt() -> 'firebase' ->> 'sign_in_provider', '') = 'anonymous' then
    raise insufficient_privilege using message = 'An active watch account is required';
  end if;
end;
$$;

revoke all on function public.require_watch_identity(text) from public, anon, authenticated;

-- 3. Watch data tables (bookmarks, continue watching, history, receipts, migration)
create sequence if not exists public.watch_progress_revision_seq;
revoke all on sequence public.watch_progress_revision_seq from public, anon, authenticated;

create table if not exists public.saved_anime (
  user_id text not null check (char_length(user_id) between 1 and 128),
  anime_id text not null check (char_length(anime_id) between 1 and 200),
  title text not null check (char_length(title) between 1 and 300),
  poster_url text check (
    poster_url is null
    or (char_length(poster_url) <= 512 and poster_url like 'https://%' and poster_url !~ '\s')
  ),
  type text not null default 'TV' check (char_length(type) between 1 and 50),
  status text not null default 'Ongoing' check (char_length(status) between 1 and 50),
  rating text check (rating is null or char_length(rating) <= 20),
  genres text[] not null default '{}' check (cardinality(genres) <= 20),
  views integer not null default 0 check (views >= 0 and views <= 2000000000),
  current_episode integer check (
    current_episode is null or (current_episode >= 0 and current_episode <= 100000)
  ),
  saved_at timestamptz not null default now(),
  primary key (user_id, anime_id)
);

create index if not exists idx_saved_anime_user_saved_at
  on public.saved_anime (user_id, saved_at desc);

create table if not exists public.watch_progress (
  user_id text not null check (char_length(user_id) between 1 and 128),
  anime_id text not null check (char_length(anime_id) between 1 and 200),
  title text not null check (char_length(title) between 1 and 300),
  poster_url text check (
    poster_url is null
    or (char_length(poster_url) <= 512 and poster_url like 'https://%' and poster_url !~ '\s')
  ),
  banner_url text check (
    banner_url is null
    or (char_length(banner_url) <= 512 and banner_url like 'https://%' and banner_url !~ '\s')
  ),
  episode_number integer not null default 1 check (episode_number >= 0 and episode_number <= 100000),
  episode_label text not null default 'EP 1' check (char_length(episode_label) between 1 and 100),
  position_seconds integer not null default 0 check (position_seconds >= 0),
  duration_seconds integer not null default 1440 check (duration_seconds between 1 and 86400),
  updated_at timestamptz not null default now(),
  revision bigint not null default nextval('public.watch_progress_revision_seq'),
  is_active boolean not null default true,
  playback_id text,
  primary key (user_id, anime_id),
  check (position_seconds <= duration_seconds)
);

create index if not exists idx_watch_progress_user_updated_at
  on public.watch_progress (user_id, updated_at desc);

create table if not exists public.watch_history (
  user_id text not null check (char_length(user_id) between 1 and 128),
  entry_id text not null check (char_length(entry_id) between 1 and 200),
  anime_id text not null check (char_length(anime_id) between 1 and 200),
  title text not null check (char_length(title) between 1 and 300),
  poster_url text check (
    poster_url is null
    or (char_length(poster_url) <= 512 and poster_url like 'https://%' and poster_url !~ '\s')
  ),
  episode_number integer not null default 1 check (episode_number >= 0 and episode_number <= 100000),
  episode_label text not null default 'Ep 1' check (char_length(episode_label) between 1 and 100),
  watched_minutes integer not null default 24 check (watched_minutes between 0 and 1440),
  watched_at timestamptz not null default now(),
  primary key (user_id, entry_id)
);

create index if not exists idx_watch_history_user_watched_at
  on public.watch_history (user_id, watched_at desc);

create table if not exists public.watch_completion_receipts (
  user_id text not null,
  operation_id text not null check (char_length(operation_id) between 1 and 80),
  retired_revision bigint,
  primary key (user_id, operation_id)
);

create table if not exists public.watch_history_epochs (
  user_id text primary key,
  generation bigint not null check (generation >= 0)
);

create table if not exists public.watch_migrations (
  user_id text primary key,
  status text not null default 'importing' check (status in ('importing', 'ready', 'paused')),
  cursors jsonb not null default '{}',
  imported jsonb not null default '{}',
  finished text[] not null default '{}'
);

alter table public.saved_anime enable row level security;
alter table public.saved_anime force row level security;
alter table public.watch_progress enable row level security;
alter table public.watch_progress force row level security;
alter table public.watch_history enable row level security;
alter table public.watch_history force row level security;
alter table public.watch_completion_receipts enable row level security;
alter table public.watch_history_epochs enable row level security;
alter table public.watch_migrations enable row level security;

revoke all on table public.saved_anime, public.watch_progress, public.watch_history from public, anon, authenticated;
grant select on table public.saved_anime, public.watch_progress, public.watch_history to anon, authenticated;
revoke all on table public.watch_completion_receipts, public.watch_history_epochs, public.watch_migrations
  from public, anon, authenticated;

drop policy if exists "saved_anime_owner_all" on public.saved_anime;
create policy "saved_anime_owner_all"
  on public.saved_anime
  for select to anon, authenticated
  using (
    coalesce(((select auth.jwt()) ->> 'iss'), '') = (select public._firebase_issuer())
    and coalesce(((select auth.jwt()) -> 'firebase' ->> 'sign_in_provider'), '') <> 'anonymous'
    and coalesce(((select auth.jwt()) ->> 'sub'), '') = user_id
  );

drop policy if exists "watch_progress_owner_all" on public.watch_progress;
create policy "watch_progress_owner_all"
  on public.watch_progress
  for select to anon, authenticated
  using (
    coalesce(((select auth.jwt()) ->> 'iss'), '') = (select public._firebase_issuer())
    and coalesce(((select auth.jwt()) -> 'firebase' ->> 'sign_in_provider'), '') <> 'anonymous'
    and coalesce(((select auth.jwt()) ->> 'sub'), '') = user_id
  );

drop policy if exists "watch_history_owner_all" on public.watch_history;
create policy "watch_history_owner_all"
  on public.watch_history
  for select to anon, authenticated
  using (
    coalesce(((select auth.jwt()) ->> 'iss'), '') = (select public._firebase_issuer())
    and coalesce(((select auth.jwt()) -> 'firebase' ->> 'sign_in_provider'), '') <> 'anonymous'
    and coalesce(((select auth.jwt()) ->> 'sub'), '') = user_id
  );

-- 4. Public profiles & media URL validation
create table if not exists public.public_profiles (
  user_id text primary key check (
    char_length(user_id) between 1 and 128 and user_id ~ '^[A-Za-z0-9_-]+$'
  ),
  display_name text not null check (char_length(display_name) between 1 and 40),
  avatar_url text check (
    avatar_url is null
    or (char_length(avatar_url) <= 512 and avatar_url like 'https://%' and avatar_url !~ '\s')
  ),
  banner_ref text not null default 'preset:c_3' check (
    (banner_ref ~ '^preset:[a-z0-9_]{1,40}$')
    or (char_length(banner_ref) <= 512 and banner_ref like 'https://%' and banner_ref !~ '\s')
  ),
  banner_blocked boolean not null default false,
  bio text not null default '' check (char_length(bio) <= 160),
  is_public boolean not null default false,
  favorite_picks jsonb not null default '[]'::jsonb,
  updated_at timestamptz not null default now()
);

create index if not exists idx_public_profiles_public
  on public.public_profiles (updated_at desc)
  where is_public = true;

create or replace function public.is_allowed_media_url(p_url text, p_allow_google boolean)
returns boolean
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_host text;
  v_hosts text[];
begin
  if p_url is null then
    return true;
  end if;
  if char_length(p_url) > 512
     or p_url not like 'https://%'
     or p_url ~ '\s'
     or p_url ~ '[[:cntrl:]]'
     or position(chr(92) in p_url) > 0 then
    return false;
  end if;

  v_host := lower(
    split_part(
      split_part(
        split_part(substring(p_url from 9), '/', 1),
        '?', 1
      ),
      '#', 1
    )
  );
  if v_host = '' or position(':' in v_host) > 0 or position('@' in v_host) > 0 then
    return false;
  end if;

  if p_allow_google and v_host ~ '^lh[0-9]+\.googleusercontent\.com$' then
    return true;
  end if;

  select allowed_media_hosts into v_hosts from public.app_media_config where id = 1;
  return v_hosts is not null and v_host = any(v_hosts);
end;
$$;

revoke all on function public.is_allowed_media_url(text, boolean) from public, anon, authenticated;

create or replace function public.validate_public_profile()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  item jsonb;
  k text;
  poster text;
  v_poster_authority text;
  note_txt text;
  aid text;
  ttl text;
begin
  new.updated_at := now();

  if coalesce(current_setting('role', true), '') <> 'service_role'
     and (
       coalesce(current_setting('request.jwt.claims', true), '') <> ''
       or session_user in ('anon', 'authenticated', 'authenticator')
     ) then
    if tg_op = 'INSERT' then
      new.banner_blocked := false;
    else
      new.banner_blocked := old.banner_blocked;
    end if;
  end if;

  if new.banner_blocked = true then
    new.banner_ref := 'preset:c_3';
  end if;

  if not public.is_allowed_media_url(new.avatar_url, true) then
    raise exception 'avatar_url host is not allowed' using errcode = '22023';
  end if;

  if new.banner_ref !~ '^preset:[a-z0-9_]{1,40}$'
     and not public.is_allowed_media_url(new.banner_ref, false) then
    raise exception 'banner_ref host is not allowed' using errcode = '22023';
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
      if char_length(poster) > 512
         or poster not like 'https://%'
         or poster ~ '\s'
         or poster ~ '[[:cntrl:]]'
         or position(chr(92) in poster) > 0 then
        raise exception 'favorite_picks.poster_url must be a short HTTPS URL' using errcode = '22023';
      end if;
      v_poster_authority := split_part(
        split_part(
          split_part(substring(poster from 9), '/', 1),
          '?', 1
        ),
        '#', 1
      );
      if v_poster_authority = ''
         or v_poster_authority = ':443'
         or position('@' in v_poster_authority) > 0
         or position('[' in v_poster_authority) > 0
         or (position(':' in v_poster_authority) > 0 and right(v_poster_authority, 4) <> ':443')
         or (position(':' in v_poster_authority) > 0 and position(':' in left(v_poster_authority, length(v_poster_authority) - 4)) > 0) then
        raise exception 'favorite_picks.poster_url has invalid authority' using errcode = '22023';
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

revoke all on function public.validate_public_profile() from public, anon, authenticated;

drop trigger if exists trg_validate_public_profile on public.public_profiles;
create trigger trg_validate_public_profile
  before insert or update on public.public_profiles
  for each row execute function public.validate_public_profile();

revoke all on table public.public_profiles from public, anon, authenticated;
grant select, insert, update on table public.public_profiles to anon, authenticated;
alter table public.public_profiles enable row level security;
alter table public.public_profiles force row level security;

drop policy if exists "public_profiles_select" on public.public_profiles;
create policy "public_profiles_select"
  on public.public_profiles for select to anon, authenticated
  using (
    coalesce(((select auth.jwt()) ->> 'iss'), '') = (select public._firebase_issuer())
    and coalesce(((select auth.jwt()) -> 'firebase' ->> 'sign_in_provider'), '') <> 'anonymous'
    and (is_public = true or coalesce(((select auth.jwt()) ->> 'sub'), '') = user_id)
  );

drop policy if exists "public_profiles_insert_owner" on public.public_profiles;
create policy "public_profiles_insert_owner"
  on public.public_profiles for insert to anon, authenticated
  with check (
    coalesce(((select auth.jwt()) ->> 'iss'), '') = (select public._firebase_issuer())
    and coalesce(((select auth.jwt()) -> 'firebase' ->> 'sign_in_provider'), '') <> 'anonymous'
    and coalesce(((select auth.jwt()) ->> 'sub'), '') = user_id
  );

drop policy if exists "public_profiles_update_owner" on public.public_profiles;
create policy "public_profiles_update_owner"
  on public.public_profiles for update to anon, authenticated
  using (
    coalesce(((select auth.jwt()) ->> 'iss'), '') = (select public._firebase_issuer())
    and coalesce(((select auth.jwt()) -> 'firebase' ->> 'sign_in_provider'), '') <> 'anonymous'
    and coalesce(((select auth.jwt()) ->> 'sub'), '') = user_id
  )
  with check (
    coalesce(((select auth.jwt()) ->> 'iss'), '') = (select public._firebase_issuer())
    and coalesce(((select auth.jwt()) -> 'firebase' ->> 'sign_in_provider'), '') <> 'anonymous'
    and coalesce(((select auth.jwt()) ->> 'sub'), '') = user_id
  );

drop policy if exists "public_profiles_delete_owner" on public.public_profiles;

-- 5. Stats, streak, level, missions, and Nobar tables
create table if not exists public.user_stats (
  user_id text primary key check (
    char_length(user_id) between 1 and 128 and user_id ~ '^[A-Za-z0-9_-]+$'
  ),
  total_xp bigint not null default 0 check (total_xp >= 0 and total_xp <= 1000000000),
  level integer not null default 1 check (level between 1 and 9999),
  current_streak integer not null default 0 check (current_streak >= 0),
  longest_streak integer not null default 0 check (longest_streak >= 0),
  last_lit_date_wib date,
  freezes_left integer not null default 1 check (freezes_left between 0 and 1),
  freeze_week_start date not null default (
    date_trunc('week', (now() at time zone 'Asia/Jakarta')::date)::date
  ),
  claimed_milestones integer[] not null default '{}'::integer[],
  last_minute_tick_at timestamptz,
  history_seeded_at timestamptz,
  restores_left integer not null default 5 check (restores_left between 0 and 5),
  restore_month_wib date not null default (
    date_trunc('month', (now() at time zone 'Asia/Jakarta')::date)::date
  ),
  recoverable_streak integer not null default 0 check (recoverable_streak >= 0),
  recoverable_missed_date date,
  total_watch_minutes integer not null default 0 check (total_watch_minutes between 0 and 10000000),
  watched_count integer not null default 0 check (watched_count between 0 and 1000000),
  genre_counts jsonb not null default '{}'::jsonb check (jsonb_typeof(genre_counts) = 'object'),
  favorite_genre text check (favorite_genre is null or char_length(favorite_genre) <= 64),
  updated_at timestamptz not null default now()
);

create index if not exists idx_user_stats_streak_rank
  on public.user_stats (current_streak desc, total_xp desc);

create index if not exists idx_user_stats_level_rank
  on public.user_stats (level desc, total_xp desc);

create table if not exists public.user_daily_activity (
  user_id text not null check (
    char_length(user_id) between 1 and 128 and user_id ~ '^[A-Za-z0-9_-]+$'
  ),
  activity_date date not null,
  minutes_watched integer not null default 0 check (minutes_watched >= 0),
  episodes_completed integer not null default 0 check (episodes_completed >= 0),
  xp_minutes integer not null default 0 check (xp_minutes >= 0),
  xp_episodes integer not null default 0 check (xp_episodes >= 0),
  xp_bonus integer not null default 0 check (xp_bonus >= 0),
  status text not null default 'pending' check (status in ('pending', 'active', 'freeze')),
  updated_at timestamptz not null default now(),
  primary key (user_id, activity_date)
);

create table if not exists public.user_episode_xp_receipts (
  user_id text not null check (
    char_length(user_id) between 1 and 128 and user_id ~ '^[A-Za-z0-9_-]+$'
  ),
  anime_id text not null check (char_length(anime_id) between 1 and 200),
  episode_number integer not null check (episode_number between 0 and 100000),
  credited_at timestamptz not null default now(),
  primary key (user_id, anime_id, episode_number)
);

create table if not exists public.user_mission_claims (
  user_id text not null,
  mission_id text not null check (char_length(mission_id) between 1 and 64),
  period_key text not null check (char_length(period_key) between 1 and 32),
  xp_awarded integer not null check (xp_awarded > 0 and xp_awarded <= 5000),
  claimed_at timestamptz not null default now(),
  primary key (user_id, mission_id, period_key)
);

create table if not exists public.user_nobar_sessions (
  user_id text not null,
  activity_date date not null,
  room_code text not null check (room_code ~ '^[A-Za-z0-9_-]{1,32}$'),
  active_minutes integer not null default 0 check (active_minutes between 0 and 240),
  is_host boolean not null default false,
  updated_at timestamptz not null default now(),
  primary key (user_id, activity_date, room_code)
);

alter table public.user_stats enable row level security;
alter table public.user_stats force row level security;
alter table public.user_daily_activity enable row level security;
alter table public.user_daily_activity force row level security;
alter table public.user_episode_xp_receipts enable row level security;
alter table public.user_episode_xp_receipts force row level security;
alter table public.user_mission_claims enable row level security;
alter table public.user_mission_claims force row level security;
alter table public.user_nobar_sessions enable row level security;
alter table public.user_nobar_sessions force row level security;

revoke all on table public.user_stats, public.user_daily_activity, public.user_mission_claims, public.user_nobar_sessions
  from public, anon, authenticated;
grant select on table public.user_stats, public.user_daily_activity, public.user_mission_claims, public.user_nobar_sessions
  to anon, authenticated;
revoke all on table public.user_episode_xp_receipts from public, anon, authenticated;

drop policy if exists "user_stats_select" on public.user_stats;
create policy "user_stats_select"
  on public.user_stats for select to anon, authenticated
  using (
    coalesce(((select auth.jwt()) ->> 'iss'), '') = (select public._firebase_issuer())
    and coalesce(((select auth.jwt()) -> 'firebase' ->> 'sign_in_provider'), '') <> 'anonymous'
    and coalesce(((select auth.jwt()) ->> 'sub'), '') = user_id
  );

drop policy if exists "user_daily_activity_select_owner" on public.user_daily_activity;
create policy "user_daily_activity_select_owner"
  on public.user_daily_activity for select to anon, authenticated
  using (
    coalesce(((select auth.jwt()) ->> 'iss'), '') = (select public._firebase_issuer())
    and coalesce(((select auth.jwt()) -> 'firebase' ->> 'sign_in_provider'), '') <> 'anonymous'
    and coalesce(((select auth.jwt()) ->> 'sub'), '') = user_id
  );

drop policy if exists "user_mission_claims_select_own" on public.user_mission_claims;
create policy "user_mission_claims_select_own"
  on public.user_mission_claims for select to anon, authenticated
  using (
    coalesce(((select auth.jwt()) ->> 'iss'), '') = (select public._firebase_issuer())
    and coalesce(((select auth.jwt()) -> 'firebase' ->> 'sign_in_provider'), '') <> 'anonymous'
    and coalesce(((select auth.jwt()) ->> 'sub'), '') = user_id
  );

drop policy if exists "user_nobar_sessions_select_own" on public.user_nobar_sessions;
create policy "user_nobar_sessions_select_own"
  on public.user_nobar_sessions for select to anon, authenticated
  using (
    coalesce(((select auth.jwt()) ->> 'iss'), '') = (select public._firebase_issuer())
    and coalesce(((select auth.jwt()) -> 'firebase' ->> 'sign_in_provider'), '') <> 'anonymous'
    and coalesce(((select auth.jwt()) ->> 'sub'), '') = user_id
  );

-- 6. Level math helpers
create or replace function public.xp_for_next_level(p_level integer)
returns integer
language sql
immutable
set search_path = ''
as $$
  select case
    when coalesce(p_level, 1) >= 9999 then 0
    else least(150 + 15 * (greatest(1, coalesce(p_level, 1)) - 1), 1500)
  end
$$;

create or replace function public.cumulative_xp_for_level(p_level integer)
returns bigint
language plpgsql
immutable
set search_path = ''
as $$
declare
  v_lvl integer := least(9999, greatest(1, coalesce(p_level, 1)));
  v_k bigint;
begin
  if v_lvl <= 91 then
    v_k := (v_lvl - 1)::bigint;
    return (15::bigint * v_k * v_k + 285::bigint * v_k) / 2::bigint;
  end if;
  return 73575::bigint + (v_lvl - 91)::bigint * 1500::bigint;
end;
$$;

create or replace function public.level_from_total_xp(p_total_xp bigint)
returns integer
language plpgsql
immutable
set search_path = ''
as $$
declare
  v_xp bigint := greatest(0::bigint, coalesce(p_total_xp, 0::bigint));
  v_lvl integer;
begin
  if v_xp >= 73575::bigint then
    return least(9999, 91 + ((v_xp - 73575::bigint) / 1500::bigint)::integer);
  end if;

  v_lvl := least(
    91,
    greatest(
      1,
      floor((-285.0 + sqrt(81225.0 + 120.0 * v_xp::double precision)) / 30.0)::integer + 1
    )
  );
  while v_lvl < 91 and public.cumulative_xp_for_level(v_lvl + 1) <= v_xp loop
    v_lvl := v_lvl + 1;
  end loop;
  while v_lvl > 1 and public.cumulative_xp_for_level(v_lvl) > v_xp loop
    v_lvl := v_lvl - 1;
  end loop;
  return v_lvl;
end;
$$;

-- 7. Internal watch/streak/missions helpers (revoked from clients)
create or replace function public.watch_history_generation(p_uid text)
returns bigint language sql stable set search_path = '' as $$
  select coalesce((select generation from public.watch_history_epochs where user_id = p_uid), 0)
$$;

create or replace function public.require_watch_owner(p_uid text)
returns void language plpgsql set search_path = '' as $$
begin
  perform public.require_watch_identity(p_uid);
  perform 1 from public.watch_migrations where user_id = p_uid and status = 'ready' for update;
  if not found then
    raise insufficient_privilege using message = 'Watch data is not ready for writes';
  end if;
end $$;

create or replace function public._build_streak_state_json(p_uid text)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_stats public.user_stats;
  v_today date := (now() at time zone 'Asia/Jakarta')::date;
  v_yesterday date := v_today - 1;
  v_week_start date := date_trunc('week', v_today)::date;
  v_today_row public.user_daily_activity;
  v_level_start bigint;
  v_week_days jsonb;
  v_can_restore boolean;
  v_recoverable integer;
begin
  select * into v_stats from public.user_stats where user_id = p_uid;
  if not found then
    return null;
  end if;

  select * into v_today_row
  from public.user_daily_activity
  where user_id = p_uid and activity_date = v_today;

  v_level_start := public.cumulative_xp_for_level(v_stats.level);
  v_recoverable := case
    when v_stats.recoverable_missed_date = v_yesterday then v_stats.recoverable_streak
    else 0
  end;
  v_can_restore := (v_stats.restores_left > 0 and v_recoverable > 0);

  select jsonb_agg(
    jsonb_build_object(
      'date', to_char(d.dt, 'YYYY-MM-DD'),
      'status', case
        when d.dt = v_today and a.status = 'active' then 'todayActive'
        when d.dt = v_today then 'todayPending'
        when d.dt > v_today then 'upcoming'
        when a.status = 'active' then 'active'
        when a.status = 'freeze' then 'freeze'
        else 'missed'
      end,
      'minutes_watched', coalesce(a.minutes_watched, 0),
      'episodes_completed', coalesce(a.episodes_completed, 0)
    )
    order by d.dt
  ) into v_week_days
  from (
    select (v_week_start + gs.i)::date as dt
    from generate_series(0, 6) as gs(i)
  ) d
  left join public.user_daily_activity a
    on a.user_id = p_uid and a.activity_date = d.dt;

  return jsonb_build_object(
    'user_id', v_stats.user_id,
    'today_wib', to_char(v_today, 'YYYY-MM-DD'),
    'week_start_wib', to_char(v_week_start, 'YYYY-MM-DD'),
    'current_streak', v_stats.current_streak,
    'longest_streak', v_stats.longest_streak,
    'is_lit_today', coalesce(v_today_row.status = 'active', false),
    'minutes_today', coalesce(v_today_row.minutes_watched, 0),
    'episodes_today', coalesce(v_today_row.episodes_completed, 0),
    'daily_target_minutes', 10,
    'freezes_left', v_stats.restores_left,
    'freezes_max', 5,
    'restores_left', v_stats.restores_left,
    'restores_max', 5,
    'restore_month_wib', to_char(v_stats.restore_month_wib, 'YYYY-MM-DD'),
    'can_restore', v_can_restore,
    'recoverable_streak', v_recoverable,
    'total_xp', v_stats.total_xp,
    'level', v_stats.level,
    'level_xp', greatest(0::bigint, v_stats.total_xp - v_level_start),
    'next_level_xp', public.xp_for_next_level(v_stats.level),
    'claimed_milestones', to_jsonb(v_stats.claimed_milestones),
    'week_days', coalesce(v_week_days, '[]'::jsonb)
  );
end;
$$;

create or replace function public._slim_streak_json(p_res jsonb)
returns jsonb
language sql
immutable
set search_path = ''
as $$
  select jsonb_build_object(
    'slim', true,
    'today_wib', p_res -> 'today_wib',
    'current_streak', p_res -> 'current_streak',
    'longest_streak', p_res -> 'longest_streak',
    'is_lit_today', p_res -> 'is_lit_today',
    'minutes_today', p_res -> 'minutes_today',
    'episodes_today', p_res -> 'episodes_today',
    'total_xp', p_res -> 'total_xp',
    'level', p_res -> 'level',
    'level_xp', p_res -> 'level_xp',
    'next_level_xp', p_res -> 'next_level_xp',
    'just_lit_today', p_res -> 'just_lit_today',
    'xp_gained', p_res -> 'xp_gained',
    'minutes_credited', p_res -> 'minutes_credited',
    'completed_missions', coalesce(p_res -> 'completed_missions', '[]'::jsonb)
  )
$$;

create or replace function public._ensure_and_sync_user_stats(p_uid text)
returns public.user_stats
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_stats public.user_stats;
  v_today date := (now() at time zone 'Asia/Jakarta')::date;
  v_yesterday date := v_today - 1;
  v_week_start date := date_trunc('week', v_today)::date;
  v_month_start date := date_trunc('month', v_today)::date;
  v_hist_eps integer := 0;
  v_seed_xp bigint := 0;
begin
  if p_uid is null or char_length(p_uid) not between 1 and 128 or p_uid !~ '^[A-Za-z0-9_-]+$' then
    raise invalid_parameter_value using message = 'Invalid user identifier';
  end if;

  insert into public.user_stats (user_id, freeze_week_start, restore_month_wib)
  values (p_uid, v_week_start, v_month_start)
  on conflict (user_id) do nothing;

  select * into v_stats from public.user_stats where user_id = p_uid for update;

  if v_stats.history_seeded_at is null then
    insert into public.user_episode_xp_receipts (user_id, anime_id, episode_number, credited_at)
    select
      p_uid,
      left(h.anime_id, 200),
      least(100000, greatest(0, h.episode_number)),
      min(least(now(), h.watched_at))
    from public.watch_history h
    where h.user_id = p_uid
      and h.anime_id is not null
      and char_length(h.anime_id) between 1 and 200
      and h.episode_number >= 0
      and coalesce(h.watched_minutes, 0) >= 5
      and h.watched_at is not null
      and h.watched_at <= now()
    group by p_uid, left(h.anime_id, 200), least(100000, greatest(0, h.episode_number))
    on conflict do nothing;

    select count(*)::integer into v_hist_eps
    from public.user_episode_xp_receipts
    where user_id = p_uid;

    v_seed_xp := least(3000::bigint, v_hist_eps::bigint * 50::bigint);
    v_stats.total_xp := greatest(v_stats.total_xp, v_seed_xp);
    v_stats.level := public.level_from_total_xp(v_stats.total_xp);
    v_stats.history_seeded_at := now();
  end if;

  if v_month_start > v_stats.restore_month_wib then
    v_stats.restores_left := 5;
    v_stats.restore_month_wib := v_month_start;
  end if;

  if v_stats.recoverable_missed_date is not null
     and v_stats.recoverable_missed_date < v_yesterday then
    v_stats.recoverable_streak := 0;
    v_stats.recoverable_missed_date := null;
  end if;

  if v_stats.current_streak > 0 and v_stats.last_lit_date_wib is not null then
    if v_stats.last_lit_date_wib = v_today - 2 then
      v_stats.recoverable_streak := greatest(v_stats.recoverable_streak, v_stats.current_streak);
      v_stats.recoverable_missed_date := v_yesterday;
      v_stats.current_streak := 0;
    elsif v_stats.last_lit_date_wib < v_today - 2 then
      v_stats.current_streak := 0;
      v_stats.recoverable_streak := 0;
      v_stats.recoverable_missed_date := null;
    end if;
  end if;

  update public.user_stats
  set total_xp = v_stats.total_xp,
      level = v_stats.level,
      current_streak = v_stats.current_streak,
      restores_left = v_stats.restores_left,
      restore_month_wib = v_stats.restore_month_wib,
      recoverable_streak = v_stats.recoverable_streak,
      recoverable_missed_date = v_stats.recoverable_missed_date,
      history_seeded_at = v_stats.history_seeded_at,
      updated_at = now()
  where user_id = p_uid
  returning * into v_stats;

  return v_stats;
end;
$$;

create or replace function public._evaluate_and_grant_missions(p_uid text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_stats public.user_stats;
  v_now timestamptz := now();
  v_today date := (v_now at time zone 'Asia/Jakarta')::date;
  v_today_key text := to_char(v_today, 'YYYY-MM-DD');
  v_week_start date := date_trunc('week', v_today)::date;
  v_week_key text := to_char(v_week_start, 'YYYY-MM-DD');
  v_week_start_ts timestamptz := (v_week_start::timestamp at time zone 'Asia/Jakarta');
  v_week_end_ts timestamptz := ((v_week_start + 7)::timestamp at time zone 'Asia/Jakarta');

  v_min_today integer := 0;
  v_ep_today integer := 0;
  v_min_week integer := 0;
  v_streak_days_week integer := 0;
  v_ep_week integer := 0;
  v_titles_week integer := 0;
  v_ep_total integer := 0;
  v_titles_total integer := 0;
  v_saved_count integer := 0;
  v_nobar_today integer := 0;
  v_nobar_week integer := 0;
  v_nobar_host_total integer := 0;
  v_profile_complete integer := 0;
  v_custom_media integer := 0;
  v_core_done integer := 0;

  v_xp_added integer := 0;
  v_completed_now jsonb := '[]'::jsonb;
  v_missions jsonb := '[]'::jsonb;
  v_m record;
  v_claimed_at timestamptz;
  v_inserted boolean;
begin
  v_stats := public._ensure_and_sync_user_stats(p_uid);

  select coalesce(minutes_watched, 0), coalesce(episodes_completed, 0)
    into v_min_today, v_ep_today
  from public.user_daily_activity
  where user_id = p_uid and activity_date = v_today;

  select
    coalesce(sum(minutes_watched), 0)::integer,
    coalesce(count(*) filter (where status = 'active'), 0)::integer
    into v_min_week, v_streak_days_week
  from public.user_daily_activity
  where user_id = p_uid and activity_date >= v_week_start and activity_date <= v_today;

  select coalesce(count(*), 0)::integer, coalesce(count(distinct anime_id), 0)::integer
    into v_ep_week, v_titles_week
  from public.user_episode_xp_receipts
  where user_id = p_uid and credited_at >= v_week_start_ts and credited_at < v_week_end_ts;

  select coalesce(count(*), 0)::integer, coalesce(count(distinct anime_id), 0)::integer
    into v_ep_total, v_titles_total
  from public.user_episode_xp_receipts
  where user_id = p_uid;

  select coalesce(count(*), 0)::integer into v_saved_count
  from public.saved_anime where user_id = p_uid;

  select coalesce(count(*) filter (where active_minutes >= 5), 0)::integer into v_nobar_today
  from public.user_nobar_sessions where user_id = p_uid and activity_date = v_today;

  select coalesce(count(distinct room_code) filter (where active_minutes >= 5), 0)::integer
    into v_nobar_week
  from public.user_nobar_sessions
  where user_id = p_uid and activity_date >= v_week_start and activity_date <= v_today;

  select coalesce(count(*) filter (where is_host and active_minutes >= 5), 0)::integer
    into v_nobar_host_total
  from public.user_nobar_sessions where user_id = p_uid;

  select
    case
      when btrim(coalesce(bio, '')) <> ''
       and jsonb_array_length(coalesce(favorite_picks, '[]'::jsonb)) >= 1
      then 1 else 0
    end,
    case
      when (coalesce(banner_ref, '') like 'https://%' and coalesce(banner_blocked, false) = false)
        or (coalesce(avatar_url, '') like 'https://%' and avatar_url !~* '^https://lh[0-9]+\.googleusercontent\.com([/?#]|$)')
      then 1 else 0
    end
    into v_profile_complete, v_custom_media
  from public.public_profiles where user_id = p_uid;

  v_profile_complete := coalesce(v_profile_complete, 0);
  v_custom_media := coalesce(v_custom_media, 0);
  v_core_done :=
    (case when v_min_today >= 10 then 1 else 0 end) +
    (case when v_ep_today >= 1 then 1 else 0 end) +
    (case when v_min_today >= 30 then 1 else 0 end);

  for v_m in
    select * from (
      values
        ('daily_watch_10m', 'daily', v_today_key, 'Nyalakan Api', 'Nonton aktif 10 menit hari ini', v_min_today, 10, 20),
        ('daily_complete_1ep', 'daily', v_today_key, 'Tuntaskan Episode', 'Selesaikan 1 episode dengan checkpoint aktif', v_ep_today, 1, 30),
        ('daily_watch_30m', 'daily', v_today_key, 'Maraton Singkat', 'Nonton aktif 30 menit hari ini', v_min_today, 30, 50),
        ('daily_watch_60m', 'daily', v_today_key, 'Penonton Setia', 'Nonton aktif 60 menit hari ini', v_min_today, 60, 75),
        ('daily_nobar_session', 'daily', v_today_key, 'Nobar Bareng', 'Nonton aktif 5 menit di room Nobar hari ini', v_nobar_today, 1, 40),
        ('daily_all_core', 'daily', v_today_key, 'Sapu Bersih', 'Selesaikan 3 misi inti harian (10m, 1 ep, 30m)', v_core_done, 3, 60),
        ('weekly_ep_5', 'weekly', v_week_key, 'Penjelajah Cerita', 'Selesaikan 5 episode unik minggu ini', v_ep_week, 5, 150),
        ('weekly_ep_12', 'weekly', v_week_key, 'Maraton Akhir Pekan', 'Selesaikan 12 episode unik minggu ini', v_ep_week, 12, 300),
        ('weekly_min_120', 'weekly', v_week_key, '2 Jam Tayang', 'Tonton aktif total 120 menit minggu ini', v_min_week, 120, 150),
        ('weekly_streak_5', 'weekly', v_week_key, 'Konsisten 5 Hari', 'Aktifkan streak 5 hari dalam minggu ini', v_streak_days_week, 5, 200),
        ('weekly_titles_3', 'weekly', v_week_key, 'Lintas Judul', 'Selesaikan episode dari 3 judul berbeda minggu ini', v_titles_week, 3, 120),
        ('weekly_nobar_2', 'weekly', v_week_key, 'Teman Nobar', 'Ikut atau host 2 room Nobar aktif minggu ini', v_nobar_week, 2, 180),
        ('once_profile_complete', 'once', 'once', 'Identitas Publik', 'Isi bio dan pilih minimal 1 anime favorit', v_profile_complete, 1, 100),
        ('once_custom_media', 'once', 'once', 'Tampilan Sendiri', 'Pasang banner atau foto profil kustom', v_custom_media, 1, 75),
        ('once_saved_5', 'once', 'once', 'Kolektor Awal', 'Simpan 5 anime ke daftar Tersimpan', v_saved_count, 5, 75),
        ('once_saved_20', 'once', 'once', 'Perpustakaan Pribadi', 'Simpan 20 anime ke daftar Tersimpan', v_saved_count, 20, 200),
        ('once_ep_10', 'once', 'once', '10 Episode Pertama', 'Selesaikan 10 episode unik', v_ep_total, 10, 200),
        ('once_ep_50', 'once', 'once', 'Penonton Aktif', 'Selesaikan 50 episode unik', v_ep_total, 50, 600),
        ('once_ep_100', 'once', 'once', '100 Episode', 'Selesaikan 100 episode unik', v_ep_total, 100, 1200),
        ('once_titles_10', 'once', 'once', '10 Judul Berbeda', 'Selesaikan episode dari 10 judul anime berbeda', v_titles_total, 10, 250),
        ('once_nobar_host', 'once', 'once', 'Host Pertama', 'Host 1 sesi Nobar aktif minimal 5 menit', v_nobar_host_total, 1, 120),
        ('once_streak_30', 'once', 'once', 'Sebulan Penuh', 'Capai rekor streak 30 hari', v_stats.longest_streak, 30, 500)
    ) as defs(id, grp, period_key, title, description, progress, target, xp_reward)
  loop
    v_claimed_at := null;
    v_inserted := false;

    select claimed_at into v_claimed_at
    from public.user_mission_claims
    where user_id = p_uid and mission_id = v_m.id and period_key = v_m.period_key;

    if v_claimed_at is null and v_m.progress >= v_m.target then
      insert into public.user_mission_claims (user_id, mission_id, period_key, xp_awarded, claimed_at)
      values (p_uid, v_m.id, v_m.period_key, v_m.xp_reward, v_now)
      on conflict (user_id, mission_id, period_key) do nothing
      returning claimed_at into v_claimed_at;

      if found then
        v_inserted := true;
        v_xp_added := v_xp_added + v_m.xp_reward;
        v_completed_now := v_completed_now || jsonb_build_array(
          jsonb_build_object(
            'id', v_m.id,
            'group', v_m.grp,
            'period_key', v_m.period_key,
            'title', v_m.title,
            'xp_reward', v_m.xp_reward
          )
        );
      end if;
    end if;

    v_missions := v_missions || jsonb_build_array(
      jsonb_build_object(
        'id', v_m.id,
        'group', v_m.grp,
        'period_key', v_m.period_key,
        'title', v_m.title,
        'description', v_m.description,
        'progress', least(v_m.progress, v_m.target),
        'target', v_m.target,
        'xp_reward', v_m.xp_reward,
        'completed', (v_claimed_at is not null or v_inserted),
        'claimed_at', case when v_claimed_at is not null then to_char(v_claimed_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"') else null end
      )
    );
  end loop;

  if v_xp_added > 0 then
    v_stats.total_xp := least(1000000000::bigint, v_stats.total_xp + v_xp_added::bigint);
    v_stats.level := public.level_from_total_xp(v_stats.total_xp);

    update public.user_stats
    set total_xp = v_stats.total_xp, level = v_stats.level, updated_at = v_now
    where user_id = p_uid;

    insert into public.user_daily_activity (user_id, activity_date, xp_bonus, updated_at)
    values (p_uid, v_today, v_xp_added, v_now)
    on conflict (user_id, activity_date) do update
      set xp_bonus = public.user_daily_activity.xp_bonus + excluded.xp_bonus,
          updated_at = v_now;
  end if;

  return jsonb_build_object(
    'today_wib', v_today_key,
    'week_start_wib', v_week_key,
    'xp_awarded_now', v_xp_added,
    'completed_missions', v_completed_now,
    'missions', v_missions
  );
end;
$function$;

create or replace function public._grant_streak_milestones(
  p_current_streak integer,
  p_claimed_milestones integer[]
)
returns table (
  claimed_milestones integer[],
  new_milestones integer[],
  xp_milestone integer
)
language plpgsql
immutable
set search_path = ''
as $$
declare
  v_claimed integer[] := coalesce(p_claimed_milestones, '{}'::integer[]);
  v_new integer[] := '{}'::integer[];
  v_xp integer := 0;
  v_m record;
begin
  for v_m in
    select * from (
      values
        (7, 100), (14, 250), (30, 600), (60, 1200),
        (100, 2500), (180, 4000), (365, 10000)
    ) as milestones(days, xp_reward)
  loop
    if coalesce(p_current_streak, 0) >= v_m.days
      and not (v_m.days = any(v_claimed))
    then
      v_claimed := array_append(v_claimed, v_m.days);
      v_new := array_append(v_new, v_m.days);
      v_xp := v_xp + v_m.xp_reward;
    end if;
  end loop;
  return query select v_claimed, v_new, v_xp;
end;
$$;

create or replace function public._apply_watch_activity(
  p_uid text,
  p_minutes_requested integer,
  p_anime_id text,
  p_episode_number integer,
  p_completed boolean,
  p_eval_missions boolean default true
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_stats public.user_stats;
  v_today date := (now() at time zone 'Asia/Jakarta')::date;
  v_yesterday date := v_today - 1;
  v_daily public.user_daily_activity;
  v_now timestamptz := now();
  v_req_min integer := least(5, greatest(0, coalesce(p_minutes_requested, 0)));
  v_elapsed_sec double precision;
  v_elapsed_cap integer;
  v_daily_room integer;
  v_min_credited integer := 0;
  v_ep_credited integer := 0;
  v_xp_min integer := 0;
  v_xp_ep integer := 0;
  v_xp_daily integer := 0;
  v_xp_milestone integer := 0;
  v_xp_total integer := 0;
  v_just_lit boolean := false;
  v_has_freeze boolean := false;
  v_new_milestones integer[] := '{}'::integer[];
  v_missions jsonb;
  v_mission_xp integer := 0;
begin
  v_stats := public._ensure_and_sync_user_stats(p_uid);

  insert into public.user_daily_activity (user_id, activity_date)
  values (p_uid, v_today)
  on conflict (user_id, activity_date) do nothing;

  select * into v_daily
  from public.user_daily_activity
  where user_id = p_uid and activity_date = v_today
  for update;

  if v_req_min > 0 then
    if v_stats.last_minute_tick_at is null then
      v_elapsed_cap := 1;
    else
      v_elapsed_sec := extract(epoch from (v_now - v_stats.last_minute_tick_at));
      v_elapsed_cap := least(5, greatest(0, floor((v_elapsed_sec + 10.0) / 60.0)::integer));
    end if;

    v_daily_room := greatest(0, 240 - v_daily.minutes_watched);
    v_min_credited := least(v_req_min, v_elapsed_cap, v_daily_room);

    if v_min_credited > 0 then
      v_xp_min := v_min_credited * 2;
      v_daily.minutes_watched := v_daily.minutes_watched + v_min_credited;
      v_daily.xp_minutes := v_daily.xp_minutes + v_xp_min;
      v_stats.total_watch_minutes := least(10000000, v_stats.total_watch_minutes + v_min_credited);

      if v_stats.last_minute_tick_at is null or v_elapsed_sec >= v_min_credited * 60.0 then
        v_stats.last_minute_tick_at := v_now;
      else
        v_stats.last_minute_tick_at :=
          v_stats.last_minute_tick_at + make_interval(secs => v_min_credited * 60);
      end if;
    end if;
  end if;

  if p_completed
    and p_anime_id is not null
    and char_length(p_anime_id) between 1 and 200
    and p_episode_number is not null
    and p_episode_number >= 0
    and v_daily.episodes_completed < 20
  then
    insert into public.user_episode_xp_receipts (user_id, anime_id, episode_number)
    values (p_uid, left(p_anime_id, 200), least(100000, p_episode_number))
    on conflict do nothing;

    if found then
      v_ep_credited := 1;
      v_xp_ep := 50;
      v_daily.episodes_completed := v_daily.episodes_completed + 1;
      v_daily.xp_episodes := v_daily.xp_episodes + v_xp_ep;
      v_stats.watched_count := least(1000000, v_stats.watched_count + 1);
    end if;
  end if;

  if v_daily.status <> 'active'
    and (v_daily.minutes_watched >= 10 or v_daily.episodes_completed >= 1)
  then
    v_daily.status := 'active';
    v_xp_daily := 20;
    v_daily.xp_bonus := v_daily.xp_bonus + v_xp_daily;
    v_just_lit := true;

    select exists (
      select 1 from public.user_daily_activity
      where user_id = p_uid and activity_date = v_yesterday and status = 'freeze'
    ) into v_has_freeze;

    if v_stats.last_lit_date_wib = v_yesterday or v_has_freeze then
      v_stats.current_streak := v_stats.current_streak + 1;
    else
      v_stats.current_streak := 1;
    end if;

    v_stats.last_lit_date_wib := v_today;
    v_stats.longest_streak := greatest(v_stats.longest_streak, v_stats.current_streak);

    select g.claimed_milestones, g.new_milestones, g.xp_milestone
      into v_stats.claimed_milestones, v_new_milestones, v_xp_milestone
    from public._grant_streak_milestones(v_stats.current_streak, v_stats.claimed_milestones) g;
    v_daily.xp_bonus := v_daily.xp_bonus + v_xp_milestone;
  end if;

  v_xp_total := v_xp_min + v_xp_ep + v_xp_daily + v_xp_milestone;
  v_stats.total_xp := least(1000000000::bigint, v_stats.total_xp + v_xp_total::bigint);
  v_stats.level := public.level_from_total_xp(v_stats.total_xp);

  update public.user_daily_activity
  set minutes_watched = v_daily.minutes_watched,
      episodes_completed = v_daily.episodes_completed,
      xp_minutes = v_daily.xp_minutes,
      xp_episodes = v_daily.xp_episodes,
      xp_bonus = v_daily.xp_bonus,
      status = v_daily.status,
      updated_at = v_now
  where user_id = p_uid and activity_date = v_today;

  update public.user_stats
  set total_xp = v_stats.total_xp,
      level = v_stats.level,
      current_streak = v_stats.current_streak,
      longest_streak = v_stats.longest_streak,
      last_lit_date_wib = v_stats.last_lit_date_wib,
      claimed_milestones = v_stats.claimed_milestones,
      last_minute_tick_at = v_stats.last_minute_tick_at,
      total_watch_minutes = v_stats.total_watch_minutes,
      watched_count = v_stats.watched_count,
      updated_at = v_now
  where user_id = p_uid;

  if p_eval_missions then
    v_missions := public._evaluate_and_grant_missions(p_uid);
    v_mission_xp := coalesce((v_missions ->> 'xp_awarded_now')::integer, 0);
  end if;

  return public._build_streak_state_json(p_uid) || jsonb_build_object(
    'just_lit_today', v_just_lit,
    'xp_gained', v_xp_total + v_mission_xp,
    'minutes_credited', v_min_credited,
    'episode_credited', v_ep_credited,
    'new_milestones', to_jsonb(v_new_milestones),
    'completed_missions', coalesce(v_missions -> 'completed_missions', '[]'::jsonb)
  );
end;
$function$;

revoke all on function
  public.watch_history_generation(text),
  public.require_watch_owner(text),
  public._build_streak_state_json(text),
  public._slim_streak_json(jsonb),
  public._ensure_and_sync_user_stats(text),
  public._evaluate_and_grant_missions(text),
  public._grant_streak_milestones(integer, integer[]),
  public._apply_watch_activity(text, integer, text, integer, boolean, boolean)
from public, anon, authenticated;

-- 8. Client-facing RPCs
create or replace function public.watch_migration_state(p_uid text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  perform public.require_watch_identity(p_uid);
  return (select to_jsonb(m) from public.watch_migrations m where m.user_id = p_uid);
end $$;

create or replace function public.claim_watch_migration(
  p_uid text,
  p_wants_import boolean default false
)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_has_data boolean;
  v_import_open boolean;
  v_status text;
  v_row public.watch_migrations;
begin
  perform public.require_watch_identity(p_uid);
  select * into v_row from public.watch_migrations where user_id = p_uid for update;
  if not found then
    v_has_data :=
      exists (select 1 from public.saved_anime where user_id = p_uid)
      or exists (select 1 from public.watch_progress where user_id = p_uid)
      or exists (select 1 from public.watch_history where user_id = p_uid);

    select coalesce(legacy_import_until > now(), false)
      into v_import_open
    from public.app_auth_config
    where id = 1;

    v_status := case
      when coalesce(p_wants_import, false) and not v_has_data and coalesce(v_import_open, false)
        then 'importing'
      else 'ready'
    end;

    insert into public.watch_migrations (user_id, status, cursors, imported, finished)
    values (p_uid, v_status, '{}'::jsonb, '{}'::jsonb, '{}'::text[])
    on conflict (user_id) do nothing;

    select * into v_row from public.watch_migrations where user_id = p_uid;
  end if;
  return to_jsonb(v_row);
end $$;

create or replace function public.import_watch_page(
  p_uid text, p_collection text, p_cursor text, p_next_cursor text, p_done boolean, p_rows jsonb
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  migration public.watch_migrations;
  v_import_open boolean := false;
  v_max_rows integer;
  v_existing_imported integer;
  inserted integer;
  v_prev_week_end timestamptz;
  v_hist_min bigint := 0;
  v_hist_cnt bigint := 0;
begin
  perform public.require_watch_identity(p_uid);
  select * into migration from public.watch_migrations where user_id = p_uid for update;
  if not found or migration.status = 'paused' then
    raise insufficient_privilege using message = 'Watch migration is not enabled';
  end if;
  if p_collection is null or p_collection not in ('saved', 'watch_progress', 'watch_history') then
    raise invalid_parameter_value using message = 'Unknown watch collection';
  end if;
  if migration.status = 'ready' or p_collection = any(migration.finished)
    or (migration.cursors->>p_collection) is distinct from p_cursor then
    return to_jsonb(migration);
  end if;

  select coalesce(legacy_import_until > now(), false)
    into v_import_open
  from public.app_auth_config
  where id = 1;
  if not coalesce(v_import_open, false) then
    raise insufficient_privilege using message = 'Legacy watch migration window is closed';
  end if;

  if p_rows is null or jsonb_typeof(p_rows) <> 'array' or jsonb_array_length(p_rows) > 100
    or p_done is null or (not p_done and (p_next_cursor is null or p_next_cursor = p_cursor or p_rows = '[]')) then
    raise invalid_parameter_value using message = 'Invalid watch migration page';
  end if;

  v_max_rows := case p_collection
    when 'saved' then 500
    when 'watch_progress' then 1000
    else 2000
  end;
  v_existing_imported := coalesce((migration.imported->>p_collection)::integer, 0);
  if v_existing_imported + jsonb_array_length(p_rows) > v_max_rows then
    raise invalid_parameter_value using message = 'Watch migration row limit exceeded';
  end if;

  if migration.cursors = '{}' and migration.finished = '{}' and (
    exists (select 1 from public.saved_anime where user_id = p_uid) or
    exists (select 1 from public.watch_progress where user_id = p_uid) or
    exists (select 1 from public.watch_history where user_id = p_uid)
  ) then
    raise invalid_parameter_value using message = 'Existing Supabase data requires reconciliation before import';
  end if;

  if p_collection = 'watch_history' and exists (
    select 1
    from jsonb_populate_recordset(null::public.watch_history, p_rows) r
    where r.watched_minutes is null or r.watched_minutes < 0 or r.watched_minutes > 1440
       or r.watched_at is null or r.watched_at > now()
  ) then
    raise invalid_parameter_value using message = 'Invalid watch history entry';
  end if;

  case p_collection
    when 'saved' then
      insert into public.saved_anime (user_id, anime_id, title, poster_url, type, status, rating,
        genres, views, current_episode, saved_at)
      select p_uid, r.anime_id, r.title, r.poster_url, r.type, r.status, r.rating,
        r.genres, r.views, r.current_episode, r.saved_at
      from jsonb_populate_recordset(null::public.saved_anime, p_rows) r
      on conflict (user_id, anime_id) do nothing;
    when 'watch_progress' then
      insert into public.watch_progress (user_id, anime_id, title, poster_url, banner_url, episode_number,
        episode_label, position_seconds, duration_seconds, updated_at)
      select p_uid, r.anime_id, r.title, r.poster_url, r.banner_url, r.episode_number,
        r.episode_label, r.position_seconds, r.duration_seconds, r.updated_at
      from jsonb_populate_recordset(null::public.watch_progress, p_rows) r
      on conflict (user_id, anime_id) do nothing;
    when 'watch_history' then
      insert into public.watch_history (user_id, entry_id, anime_id, title, poster_url, episode_number,
        episode_label, watched_minutes, watched_at)
      select p_uid, r.entry_id, r.anime_id, r.title, r.poster_url, r.episode_number,
        r.episode_label, r.watched_minutes, r.watched_at
      from jsonb_populate_recordset(null::public.watch_history, p_rows) r
      on conflict (user_id, entry_id) do nothing;
  end case;
  get diagnostics inserted = row_count;
  update public.watch_migrations as m set
    cursors = m.cursors || jsonb_build_object(p_collection, p_next_cursor),
    imported = m.imported || jsonb_build_object(p_collection, v_existing_imported + inserted),
    finished = case when p_done then array_append(m.finished, p_collection) else m.finished end,
    status = case when p_done and cardinality(m.finished) = 2 then 'ready' else m.status end
  where m.user_id = p_uid returning * into migration;

  if p_done and migration.status = 'ready' then
    v_prev_week_end := (date_trunc('week', (now() at time zone 'Asia/Jakarta')::date)::timestamp at time zone 'Asia/Jakarta') - interval '1 second';
    insert into public.user_episode_xp_receipts (user_id, anime_id, episode_number, credited_at)
    select
      p_uid,
      left(h.anime_id, 200),
      least(100000, greatest(0, h.episode_number)),
      min(least(now(), h.watched_at, v_prev_week_end))
    from public.watch_history h
    where h.user_id = p_uid
      and h.anime_id is not null
      and char_length(h.anime_id) between 1 and 200
      and h.episode_number >= 0
      and coalesce(h.watched_minutes, 0) >= 5
      and h.watched_at is not null
      and h.watched_at <= now()
    group by left(h.anime_id, 200), least(100000, greatest(0, h.episode_number))
    on conflict (user_id, anime_id, episode_number) do nothing;

    perform public._ensure_and_sync_user_stats(p_uid);
    select
      coalesce(sum(least(1440, greatest(0, h.watched_minutes))::bigint), 0),
      coalesce(count(*)::bigint, 0)
    into v_hist_min, v_hist_cnt
    from public.watch_history h where h.user_id = p_uid;

    update public.user_stats
    set total_watch_minutes = least(10000000::bigint, greatest(total_watch_minutes::bigint, v_hist_min))::integer,
        watched_count = least(1000000::bigint, greatest(watched_count::bigint, v_hist_cnt))::integer,
        updated_at = now()
    where user_id = p_uid;
  end if;

  return to_jsonb(migration);
end $$;

create or replace function public.watch_playback_state(p_uid text, p_anime_id text)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  perform public.require_watch_owner(p_uid);
  return jsonb_build_object(
    'history_generation', public.watch_history_generation(p_uid),
    'revision', coalesce((select revision from public.watch_progress
                           where user_id = p_uid and anime_id = p_anime_id), 0)
  );
end $$;

create or replace function public.set_watch_bookmark(p_uid text, p_anime_id text, p_entry jsonb)
returns void language plpgsql security definer set search_path = '' as $$
declare
  entry public.saved_anime;
begin
  perform public.require_watch_owner(p_uid);
  if p_entry is null then
    delete from public.saved_anime where user_id = p_uid and anime_id = p_anime_id;
    return;
  end if;
  entry := jsonb_populate_record(null::public.saved_anime, p_entry);
  insert into public.saved_anime (user_id, anime_id, title, poster_url, type, status, rating,
    genres, views, current_episode, saved_at)
  values (p_uid, p_anime_id, entry.title, entry.poster_url, entry.type, entry.status, entry.rating,
    entry.genres, entry.views, entry.current_episode, now())
  on conflict (user_id, anime_id) do update set title = excluded.title, poster_url = excluded.poster_url,
    type = excluded.type, status = excluded.status, rating = excluded.rating, genres = excluded.genres,
    views = excluded.views, current_episode = excluded.current_episode, saved_at = excluded.saved_at;
end $$;

create or replace function public.clear_watch_collection(p_uid text, p_collection text)
returns void language plpgsql security definer set search_path = '' as $$
begin
  perform public.require_watch_owner(p_uid);
  case p_collection
    when 'saved' then delete from public.saved_anime where user_id = p_uid;
    when 'history' then
      insert into public.watch_history_epochs as epoch (user_id, generation) values (p_uid, 1)
      on conflict (user_id) do update set generation = epoch.generation + 1;
      delete from public.watch_progress where user_id = p_uid;
      delete from public.watch_history where user_id = p_uid;
    else raise invalid_parameter_value using message = 'Unknown watch collection';
  end case;
end $$;

create or replace function public.save_watch_checkpoint(
  p_uid text, p_expected_revision bigint, p_entry jsonb, p_slim boolean default false
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  entry public.watch_progress;
  saved public.watch_progress;
  playback text := p_entry->>'playback_id';
begin
  perform public.require_watch_owner(p_uid);
  if coalesce((p_entry->>'history_generation')::bigint, 0) <> public.watch_history_generation(p_uid) then
    return null;
  end if;
  entry := jsonb_populate_record(null::public.watch_progress, p_entry);
  if exists (select 1 from public.watch_completion_receipts
             where user_id = p_uid and operation_id = playback) then
    return null;
  end if;
  if p_expected_revision = 0 then
    insert into public.watch_progress (
      user_id, anime_id, title, poster_url, banner_url,
      episode_number, episode_label, position_seconds, duration_seconds, playback_id
    ) values (
      p_uid, entry.anime_id, entry.title, entry.poster_url, entry.banner_url,
      entry.episode_number, entry.episode_label, entry.position_seconds, entry.duration_seconds, playback
    ) on conflict (user_id, anime_id) do nothing returning * into saved;
  end if;
  if saved.anime_id is null then
    update public.watch_progress p set title = entry.title, poster_url = entry.poster_url,
      banner_url = entry.banner_url, episode_number = entry.episode_number,
      episode_label = entry.episode_label, position_seconds = entry.position_seconds,
      duration_seconds = entry.duration_seconds, updated_at = now(),
      revision = nextval('public.watch_progress_revision_seq'), is_active = true, playback_id = playback
    where p.user_id = p_uid and p.anime_id = entry.anime_id
      and (p.revision = p_expected_revision or (
        p.playback_id = p_entry->>'previous_playback_id' and p.episode_number <> entry.episode_number
      ))
    returning * into saved;
  end if;
  return case
    when saved.anime_id is null then null
    when coalesce(p_slim, false) then jsonb_build_object(
      'revision', saved.revision,
      'updated_at', to_char(saved.updated_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
      'playback_id', saved.playback_id
    )
    else to_jsonb(saved)
  end;
end $$;

create or replace function public.complete_watch_episode(
  p_uid text, p_operation_id text, p_expected_revision bigint, p_entry jsonb
) returns jsonb language plpgsql security definer set search_path = '' as $function$
declare
  entry public.watch_history;
  retired bigint;
  v_retired_pos integer := 0;
  v_retired_dur integer := 0;
  v_streak jsonb;
begin
  perform public.require_watch_owner(p_uid);
  if coalesce((p_entry->>'history_generation')::bigint, 0) <> public.watch_history_generation(p_uid) then
    return jsonb_build_object('applied', false);
  end if;
  insert into public.watch_completion_receipts (user_id, operation_id)
    values (p_uid, p_operation_id) on conflict do nothing;
  if not found then
    select retired_revision into retired from public.watch_completion_receipts
      where user_id = p_uid and operation_id = p_operation_id;
    return jsonb_build_object('applied', true, 'retired_revision', retired);
  end if;

  perform public._ensure_and_sync_user_stats(p_uid);

  entry := jsonb_populate_record(null::public.watch_history, p_entry);
  entry.watched_at := least(coalesce(entry.watched_at, now()), now());

  insert into public.watch_history as h (
    user_id, entry_id, anime_id, title, poster_url, episode_number,
    episode_label, watched_minutes, watched_at
  ) values (
    p_uid, entry.entry_id, entry.anime_id, entry.title, entry.poster_url,
    entry.episode_number, entry.episode_label, entry.watched_minutes, entry.watched_at
  ) on conflict (user_id, entry_id) do update set title = excluded.title,
    poster_url = excluded.poster_url, episode_label = excluded.episode_label,
    watched_minutes = excluded.watched_minutes, watched_at = excluded.watched_at
  where h.watched_at <= excluded.watched_at;

  with target as (
    select revision, position_seconds, duration_seconds from public.watch_progress
    where user_id = p_uid and anime_id = entry.anime_id and episode_number = entry.episode_number
      and (revision = p_expected_revision or playback_id = p_operation_id) and is_active
    for update
  )
  update public.watch_progress as p set is_active = false, position_seconds = 0,
    revision = nextval('public.watch_progress_revision_seq')
  from target where p.user_id = p_uid and p.anime_id = entry.anime_id and p.revision = target.revision
  returning target.revision, coalesce(target.position_seconds, 0), coalesce(target.duration_seconds, 0)
    into retired, v_retired_pos, v_retired_dur;

  update public.watch_completion_receipts set retired_revision = retired
    where user_id = p_uid and operation_id = p_operation_id;

  if retired is not null
     and v_retired_dur >= 60
     and v_retired_pos >= floor(v_retired_dur * 0.70) then
    v_streak := public._apply_watch_activity(p_uid, 0, entry.anime_id, entry.episode_number, true);
  else
    v_streak := public._build_streak_state_json(p_uid);
  end if;
  return jsonb_build_object('applied', true, 'retired_revision', retired, 'streak', v_streak);
end $function$;

create or replace function public.get_my_streak_state(p_uid text)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  perform public.require_watch_identity(p_uid);
  perform public._ensure_and_sync_user_stats(p_uid);
  return public._build_streak_state_json(p_uid);
end $$;

create or replace function public.record_watch_minutes(
  p_uid text, p_delta_minutes integer, p_slim boolean default false
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_res jsonb;
begin
  perform public.require_watch_identity(p_uid);
  v_res := public._apply_watch_activity(
    p_uid, least(5, greatest(0, coalesce(p_delta_minutes, 0))), null, null, false, true
  );
  if coalesce(p_slim, false) then
    return public._slim_streak_json(v_res);
  end if;
  return v_res;
end $$;

create or replace function public.restore_my_streak(p_uid text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_stats public.user_stats;
  v_today date := (now() at time zone 'Asia/Jakarta')::date;
  v_yesterday date := v_today - 1;
  v_now timestamptz := now();
  v_today_lit boolean := false;
  v_xp_milestone integer := 0;
  v_new_milestones integer[] := '{}'::integer[];
  v_missions jsonb;
  v_mission_xp integer := 0;
begin
  perform public.require_watch_identity(p_uid);
  v_stats := public._ensure_and_sync_user_stats(p_uid);

  if v_stats.restores_left <= 0
     or v_stats.recoverable_streak <= 0
     or v_stats.recoverable_missed_date is distinct from v_yesterday then
    return public._build_streak_state_json(p_uid) || jsonb_build_object(
      'restored', false, 'xp_gained', 0,
      'new_milestones', '[]'::jsonb, 'completed_missions', '[]'::jsonb
    );
  end if;

  select exists (
    select 1 from public.user_daily_activity
    where user_id = p_uid and activity_date = v_today and status = 'active'
  ) into v_today_lit;

  insert into public.user_daily_activity (user_id, activity_date, status, updated_at)
  values (p_uid, v_yesterday, 'freeze', v_now)
  on conflict (user_id, activity_date) do update
    set status = 'freeze', updated_at = v_now
    where user_daily_activity.status = 'pending';

  v_stats.restores_left := v_stats.restores_left - 1;

  if v_today_lit then
    v_stats.current_streak := v_stats.recoverable_streak + 1;
    v_stats.last_lit_date_wib := v_today;

    select g.claimed_milestones, g.new_milestones, g.xp_milestone
      into v_stats.claimed_milestones, v_new_milestones, v_xp_milestone
    from public._grant_streak_milestones(v_stats.current_streak, v_stats.claimed_milestones) g;

    if v_xp_milestone > 0 then
      v_stats.total_xp := least(1000000000::bigint, v_stats.total_xp + v_xp_milestone::bigint);
      v_stats.level := public.level_from_total_xp(v_stats.total_xp);
      update public.user_daily_activity
      set xp_bonus = xp_bonus + v_xp_milestone, updated_at = v_now
      where user_id = p_uid and activity_date = v_today;
    end if;
  else
    v_stats.current_streak := v_stats.recoverable_streak;
    v_stats.last_lit_date_wib := v_yesterday;
  end if;

  v_stats.longest_streak := greatest(v_stats.longest_streak, v_stats.current_streak);
  v_stats.recoverable_streak := 0;
  v_stats.recoverable_missed_date := null;

  update public.user_stats
  set current_streak = v_stats.current_streak,
      longest_streak = v_stats.longest_streak,
      last_lit_date_wib = v_stats.last_lit_date_wib,
      restores_left = v_stats.restores_left,
      recoverable_streak = v_stats.recoverable_streak,
      recoverable_missed_date = v_stats.recoverable_missed_date,
      claimed_milestones = v_stats.claimed_milestones,
      total_xp = v_stats.total_xp,
      level = v_stats.level,
      updated_at = v_now
  where user_id = p_uid;

  v_missions := public._evaluate_and_grant_missions(p_uid);
  v_mission_xp := coalesce((v_missions ->> 'xp_awarded_now')::integer, 0);

  return public._build_streak_state_json(p_uid) || jsonb_build_object(
    'restored', true,
    'xp_gained', v_xp_milestone + v_mission_xp,
    'new_milestones', to_jsonb(v_new_milestones),
    'completed_missions', coalesce(v_missions -> 'completed_missions', '[]'::jsonb)
  );
end $$;

create or replace function public.get_my_missions(p_uid text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_missions jsonb;
begin
  perform public.require_watch_identity(p_uid);
  v_missions := public._evaluate_and_grant_missions(p_uid);
  return v_missions || jsonb_build_object('streak', public._build_streak_state_json(p_uid));
end $$;

create or replace function public.record_nobar_activity(
  p_uid text, p_delta_minutes integer, p_room_code text,
  p_is_host boolean default false, p_slim boolean default false
) returns jsonb language plpgsql security definer set search_path = '' as $function$
declare
  v_today date := (now() at time zone 'Asia/Jakarta')::date;
  v_room text := upper(btrim(coalesce(p_room_code, '')));
  v_room_exists boolean := false;
  v_rooms_today integer := 0;
  v_res jsonb;
  v_min_credited integer := 0;
  v_eval jsonb;
  v_total_xp_gained integer := 0;
  v_out jsonb;
begin
  perform public.require_watch_identity(p_uid);
  if v_room !~ '^[A-Za-z0-9_-]{1,32}$' then
    raise invalid_parameter_value using message = 'Invalid room code';
  end if;

  v_res := public._apply_watch_activity(
    p_uid, least(5, greatest(0, coalesce(p_delta_minutes, 0))), null, null, false, false
  );
  v_min_credited := coalesce((v_res ->> 'minutes_credited')::integer, 0);
  v_total_xp_gained := coalesce((v_res ->> 'xp_gained')::integer, 0);

  if v_min_credited > 0 then
    select exists (
      select 1 from public.user_nobar_sessions
      where user_id = p_uid and activity_date = v_today and room_code = v_room
    ) into v_room_exists;

    if not v_room_exists then
      select count(*)::integer into v_rooms_today
      from public.user_nobar_sessions
      where user_id = p_uid and activity_date = v_today;
    end if;

    if v_room_exists or v_rooms_today < 5 then
      insert into public.user_nobar_sessions (
        user_id, activity_date, room_code, active_minutes, is_host, updated_at
      ) values (
        p_uid, v_today, v_room, least(240, v_min_credited), coalesce(p_is_host, false), now()
      )
      on conflict (user_id, activity_date, room_code) do update
        set active_minutes = least(240, public.user_nobar_sessions.active_minutes + excluded.active_minutes),
            updated_at = now();
    end if;
  end if;

  v_eval := public._evaluate_and_grant_missions(p_uid);
  v_total_xp_gained := v_total_xp_gained + coalesce((v_eval ->> 'xp_awarded_now')::integer, 0);

  v_out := public._build_streak_state_json(p_uid) || jsonb_build_object(
    'just_lit_today', coalesce((v_res ->> 'just_lit_today')::boolean, false),
    'xp_gained', v_total_xp_gained,
    'minutes_credited', v_min_credited,
    'episode_credited', 0,
    'new_milestones', coalesce(v_res -> 'new_milestones', '[]'::jsonb),
    'completed_missions', coalesce(v_eval -> 'completed_missions', '[]'::jsonb)
  );
  if coalesce(p_slim, false) then
    return public._slim_streak_json(v_out);
  end if;
  return v_out;
end $function$;

create or replace function public.get_my_profile_stats(p_uid text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  v_row public.user_stats;
begin
  perform public.require_watch_identity(p_uid);
  select * into v_row from public.user_stats where user_id = p_uid;
  if not found then
    return jsonb_build_object(
      'uid', p_uid, 'total_watch_minutes', 0, 'watched_count', 0,
      'genre_counts', '{}'::jsonb, 'favorite_genre', null, 'updated_at', null
    );
  end if;
  return jsonb_build_object(
    'uid', v_row.user_id,
    'total_watch_minutes', v_row.total_watch_minutes,
    'watched_count', v_row.watched_count,
    'genre_counts', v_row.genre_counts,
    'favorite_genre', v_row.favorite_genre,
    'updated_at', to_char(v_row.updated_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')
  );
end $$;

create or replace function public.record_watched_genres(p_uid text, p_genres text[])
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_stats public.user_stats;
  v_counts jsonb;
  v_genre text;
  v_cur bigint;
  v_bounded jsonb;
  v_fav text;
begin
  perform public.require_watch_identity(p_uid);
  v_stats := public._ensure_and_sync_user_stats(p_uid);
  v_counts := coalesce(v_stats.genre_counts, '{}'::jsonb);

  if p_genres is not null then
    for v_genre in
      select distinct left(btrim(g), 64)
      from unnest(p_genres) as g
      where g is not null and char_length(btrim(g)) between 1 and 64
      limit 10
    loop
      v_cur := case
        when jsonb_typeof(v_counts -> v_genre) = 'number'
        then greatest(0::bigint, (v_counts ->> v_genre)::bigint)
        else 0::bigint
      end;
      v_counts := jsonb_set(
        v_counts, array[v_genre], to_jsonb(least(2000000000::bigint, v_cur + 1)), true
      );
    end loop;
  end if;

  with top_genres as (
    select
      e.key,
      case
        when jsonb_typeof(e.value) = 'number'
        then greatest(0::bigint, (e.value #>> '{}')::bigint)
        else 0::bigint
      end as cnt
    from jsonb_each(v_counts) e
    where char_length(btrim(e.key)) between 1 and 64
    order by cnt desc, e.key asc
    limit 40
  )
  select
    coalesce(jsonb_object_agg(key, cnt), '{}'::jsonb),
    (select key from top_genres where cnt > 0 order by cnt desc, key asc limit 1)
  into v_bounded, v_fav
  from top_genres where cnt > 0;

  update public.user_stats
  set genre_counts = coalesce(v_bounded, '{}'::jsonb),
      favorite_genre = v_fav,
      updated_at = now()
  where user_id = p_uid;

  return jsonb_build_object(
    'favorite_genre', v_fav,
    'genre_counts', coalesce(v_bounded, '{}'::jsonb)
  );
end $$;

create or replace function public.get_public_user_stats(p_uid text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  v_expected_iss text := public._firebase_issuer();
  v_iss text := coalesce(((select auth.jwt()) ->> 'iss'), '');
  v_sub text := coalesce(((select auth.jwt()) ->> 'sub'), '');
  v_today date := (now() at time zone 'Asia/Jakarta')::date;
  v_allowed boolean := false;
  v_row record;
begin
  if v_expected_iss is null
     or v_iss <> v_expected_iss
     or v_sub = ''
     or coalesce(((select auth.jwt()) -> 'firebase' ->> 'sign_in_provider'), '') = 'anonymous' then
    raise insufficient_privilege using message = 'An active account is required';
  end if;
  if p_uid is null or char_length(p_uid) not between 1 and 128 or p_uid !~ '^[A-Za-z0-9_-]+$' then
    return null;
  end if;

  if p_uid = v_sub then
    v_allowed := true;
  else
    select coalesce(p.is_public, false) into v_allowed
    from public.public_profiles p where p.user_id = p_uid;
    v_allowed := coalesce(v_allowed, false);
  end if;
  if not v_allowed then return null; end if;

  select
    s.user_id, s.total_xp, s.level,
    case when s.last_lit_date_wib >= (v_today - 1) then coalesce(s.current_streak, 0) else 0 end::integer as current_streak,
    s.longest_streak
  into v_row
  from public.user_stats s where s.user_id = p_uid;
  if not found then return null; end if;

  return jsonb_build_object(
    'user_id', v_row.user_id, 'total_xp', v_row.total_xp, 'level', v_row.level,
    'current_streak', v_row.current_streak, 'longest_streak', v_row.longest_streak
  );
end $$;

create or replace function public.get_leaderboard(
  p_metric text default 'streak', p_limit integer default 50
) returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  v_expected_iss text := public._firebase_issuer();
  v_iss text := coalesce(((select auth.jwt()) ->> 'iss'), '');
  v_sub text := coalesce(((select auth.jwt()) ->> 'sub'), '');
  v_today date := (now() at time zone 'Asia/Jakarta')::date;
  v_metric text := case when p_metric = 'level' then 'level' else 'streak' end;
  v_limit integer := least(50, greatest(1, coalesce(p_limit, 50)));
  v_entries jsonb := '[]'::jsonb;
  v_total_public integer := 0;
  v_my_rank integer := null;
  v_my_entry jsonb := null;
  v_my_is_public boolean := false;
begin
  if v_expected_iss is null
     or v_iss <> v_expected_iss
     or v_sub = ''
     or coalesce(((select auth.jwt()) -> 'firebase' ->> 'sign_in_provider'), '') = 'anonymous' then
    raise insufficient_privilege using message = 'An active account is required';
  end if;

  select coalesce(p.is_public, false) into v_my_is_public
  from public.public_profiles p where p.user_id = v_sub;
  v_my_is_public := coalesce(v_my_is_public, false);

  with eff as (
    select
      p.user_id, p.display_name, p.avatar_url,
      case when p.banner_blocked then 'preset:c_3' else p.banner_ref end as banner_ref,
      case when s.last_lit_date_wib >= (v_today - 1) then coalesce(s.current_streak, 0) else 0 end::integer as current_streak,
      coalesce(s.longest_streak, 0)::integer as longest_streak,
      coalesce(s.level, 1)::integer as level,
      coalesce(s.total_xp, 0)::bigint as total_xp
    from public.public_profiles p
    left join public.user_stats s on s.user_id = p.user_id
    where p.is_public = true
  ),
  ranked as (
    select
      row_number() over (
        order by
          case when v_metric = 'streak' then e.current_streak else e.level end desc,
          e.total_xp desc, e.user_id asc
      )::integer as rank_pos,
      e.*, (e.user_id = v_sub) as is_current_user
    from eff e
  )
  select
    (select count(*)::integer from ranked),
    (select r.rank_pos from ranked r where r.user_id = v_sub limit 1),
    (
      select jsonb_build_object(
        'rank', r.rank_pos, 'user_id', r.user_id, 'display_name', r.display_name,
        'avatar_url', r.avatar_url, 'banner_ref', r.banner_ref,
        'current_streak', r.current_streak, 'longest_streak', r.longest_streak,
        'level', r.level, 'total_xp', r.total_xp, 'is_current_user', true
      ) from ranked r where r.user_id = v_sub limit 1
    ),
    coalesce(
      (
        select jsonb_agg(
          jsonb_build_object(
            'rank', r.rank_pos, 'user_id', r.user_id, 'display_name', r.display_name,
            'avatar_url', r.avatar_url, 'banner_ref', r.banner_ref,
            'current_streak', r.current_streak, 'longest_streak', r.longest_streak,
            'level', r.level, 'total_xp', r.total_xp, 'is_current_user', r.is_current_user
          ) order by r.rank_pos asc
        ) from (select * from ranked order by rank_pos asc limit v_limit) r
      ), '[]'::jsonb
    )
  into v_total_public, v_my_rank, v_my_entry, v_entries;

  return jsonb_build_object(
    'metric', v_metric,
    'total_public', coalesce(v_total_public, 0),
    'my_rank', v_my_rank,
    'my_entry', v_my_entry,
    'my_is_public', v_my_is_public,
    'entries', coalesce(v_entries, '[]'::jsonb)
  );
end $$;

revoke all on function
  public.watch_migration_state(text),
  public.claim_watch_migration(text, boolean),
  public.import_watch_page(text, text, text, text, boolean, jsonb),
  public.watch_playback_state(text, text),
  public.set_watch_bookmark(text, text, jsonb),
  public.clear_watch_collection(text, text),
  public.save_watch_checkpoint(text, bigint, jsonb, boolean),
  public.complete_watch_episode(text, text, bigint, jsonb),
  public.get_my_streak_state(text),
  public.record_watch_minutes(text, integer, boolean),
  public.restore_my_streak(text),
  public.get_my_missions(text),
  public.record_nobar_activity(text, integer, text, boolean, boolean),
  public.get_my_profile_stats(text),
  public.record_watched_genres(text, text[]),
  public.get_public_user_stats(text),
  public.get_leaderboard(text, integer)
from public;

grant execute on function
  public.watch_migration_state(text),
  public.claim_watch_migration(text, boolean),
  public.import_watch_page(text, text, text, text, boolean, jsonb),
  public.watch_playback_state(text, text),
  public.set_watch_bookmark(text, text, jsonb),
  public.clear_watch_collection(text, text),
  public.save_watch_checkpoint(text, bigint, jsonb, boolean),
  public.complete_watch_episode(text, text, bigint, jsonb),
  public.get_my_streak_state(text),
  public.record_watch_minutes(text, integer, boolean),
  public.restore_my_streak(text),
  public.get_my_missions(text),
  public.record_nobar_activity(text, integer, text, boolean, boolean),
  public.get_my_profile_stats(text),
  public.record_watched_genres(text, text[]),
  public.get_public_user_stats(text),
  public.get_leaderboard(text, integer)
to anon, authenticated;

commit;
