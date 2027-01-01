  -- Tahap 1: Supabase-Only cutover schema, dynamic Firebase issuer config,
-- once-only claim_watch_migration, profile aggregate counters/RPCs,
-- slim heartbeat/checkpoint returns, and InitPlan RLS cleanup.

begin;

-- 1. Single-row Firebase Auth project config (replaces hardcoded omnime-7a477).
create table if not exists public.app_auth_config (
  id smallint primary key default 1 check (id = 1),
  firebase_project_id text not null
    check (
      char_length(firebase_project_id) between 4 and 64
      and firebase_project_id ~ '^[a-z0-9][a-z0-9-]*[a-z0-9]$'
    )
    constraint replace_your_firebase_project_id
    check (firebase_project_id <> 'your-firebase-project-id')
);

insert into public.app_auth_config (id, firebase_project_id)
values (1, 'omnime-7a477')
on conflict (id) do nothing;

alter table public.app_auth_config enable row level security;
revoke all on table public.app_auth_config from public, anon, authenticated;

-- Exposed read-only to PostgREST roles so RLS InitPlans resolve without 42501.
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

-- 2. Dynamic issuer checks across watch identity and public RPCs.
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
     or coalesce(auth.jwt() ->> 'iss', '') <> v_iss then
    raise insufficient_privilege using message = 'An active watch account is required';
  end if;
end;
$$;

revoke all on function public.require_watch_identity(text) from public, anon, authenticated;

create or replace function public.get_public_user_stats(p_uid text)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_expected_iss text := public._firebase_issuer();
  v_iss text := coalesce(((select auth.jwt()) ->> 'iss'), '');
  v_sub text := coalesce(((select auth.jwt()) ->> 'sub'), '');
  v_today date := (now() at time zone 'Asia/Jakarta')::date;
  v_allowed boolean := false;
  v_row record;
begin
  if v_expected_iss is null or v_iss <> v_expected_iss or v_sub = '' then
    raise insufficient_privilege using message = 'An active account is required';
  end if;
  if p_uid is null or char_length(p_uid) not between 1 and 128 or p_uid !~ '^[A-Za-z0-9_-]+$' then
    return null;
  end if;

  if p_uid = v_sub then
    v_allowed := true;
  else
    select coalesce(p.is_public, false)
      into v_allowed
    from public.public_profiles p
    where p.user_id = p_uid;
    v_allowed := coalesce(v_allowed, false);
  end if;

  if not v_allowed then
    return null;
  end if;

  select
    s.user_id,
    s.total_xp,
    s.level,
    case
      when s.last_lit_date_wib >= (v_today - 1) then coalesce(s.current_streak, 0)
      else 0
    end::integer as current_streak,
    s.longest_streak
  into v_row
  from public.user_stats s
  where s.user_id = p_uid;

  if not found then
    return null;
  end if;

  return jsonb_build_object(
    'user_id', v_row.user_id,
    'total_xp', v_row.total_xp,
    'level', v_row.level,
    'current_streak', v_row.current_streak,
    'longest_streak', v_row.longest_streak
  );
end;
$$;

revoke all on function public.get_public_user_stats(text) from public;
grant execute on function public.get_public_user_stats(text) to anon, authenticated;

create or replace function public.get_leaderboard(
  p_metric text default 'streak',
  p_limit integer default 50
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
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
  if v_expected_iss is null or v_iss <> v_expected_iss or v_sub = '' then
    raise insufficient_privilege using message = 'An active account is required';
  end if;

  select coalesce(p.is_public, false)
    into v_my_is_public
  from public.public_profiles p
  where p.user_id = v_sub;
  v_my_is_public := coalesce(v_my_is_public, false);

  with eff as (
    select
      p.user_id,
      p.display_name,
      p.avatar_url,
      case when p.banner_blocked then 'preset:c_3' else p.banner_ref end as banner_ref,
      case
        when s.last_lit_date_wib >= (v_today - 1) then coalesce(s.current_streak, 0)
        else 0
      end::integer as current_streak,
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
          e.total_xp desc,
          e.user_id asc
      )::integer as rank_pos,
      e.*,
      (e.user_id = v_sub) as is_current_user
    from eff e
  )
  select
    (select count(*)::integer from ranked),
    (select r.rank_pos from ranked r where r.user_id = v_sub limit 1),
    (
      select jsonb_build_object(
        'rank', r.rank_pos,
        'user_id', r.user_id,
        'display_name', r.display_name,
        'avatar_url', r.avatar_url,
        'banner_ref', r.banner_ref,
        'current_streak', r.current_streak,
        'longest_streak', r.longest_streak,
        'level', r.level,
        'total_xp', r.total_xp,
        'is_current_user', true
      )
      from ranked r
      where r.user_id = v_sub
      limit 1
    ),
    coalesce(
      (
        select jsonb_agg(
          jsonb_build_object(
            'rank', r.rank_pos,
            'user_id', r.user_id,
            'display_name', r.display_name,
            'avatar_url', r.avatar_url,
            'banner_ref', r.banner_ref,
            'current_streak', r.current_streak,
            'longest_streak', r.longest_streak,
            'level', r.level,
            'total_xp', r.total_xp,
            'is_current_user', r.is_current_user
          )
          order by r.rank_pos asc
        )
        from (select * from ranked order by rank_pos asc limit v_limit) r
      ),
      '[]'::jsonb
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
end;
$$;

revoke all on function public.get_leaderboard(text, integer) from public;
grant execute on function public.get_leaderboard(text, integer) to anon, authenticated;

-- 3. Update RLS policies to (select public._firebase_issuer()) and drop watch_ready_*.
drop policy if exists watch_ready_saved on public.saved_anime;
drop policy if exists watch_ready_progress on public.watch_progress;
drop policy if exists watch_ready_history on public.watch_history;

drop policy if exists "user_stats_select" on public.user_stats;
create policy "user_stats_select"
  on public.user_stats
  for select
  to anon, authenticated
  using (
    coalesce(((select auth.jwt()) ->> 'iss'), '') = (select public._firebase_issuer())
    and coalesce(((select auth.jwt()) ->> 'sub'), '') = user_id
  );

drop policy if exists "user_daily_activity_select_owner" on public.user_daily_activity;
create policy "user_daily_activity_select_owner"
  on public.user_daily_activity
  for select
  to anon, authenticated
  using (
    coalesce(((select auth.jwt()) ->> 'iss'), '') = (select public._firebase_issuer())
    and coalesce(((select auth.jwt()) ->> 'sub'), '') = user_id
  );

drop policy if exists "user_mission_claims_select_own" on public.user_mission_claims;
create policy "user_mission_claims_select_own"
  on public.user_mission_claims
  for select
  to anon, authenticated
  using (
    coalesce(((select auth.jwt()) ->> 'iss'), '') = (select public._firebase_issuer())
    and coalesce(((select auth.jwt()) ->> 'sub'), '') = user_id
  );

drop policy if exists "user_nobar_sessions_select_own" on public.user_nobar_sessions;
create policy "user_nobar_sessions_select_own"
  on public.user_nobar_sessions
  for select
  to anon, authenticated
  using (
    coalesce(((select auth.jwt()) ->> 'iss'), '') = (select public._firebase_issuer())
    and coalesce(((select auth.jwt()) ->> 'sub'), '') = user_id
  );

drop policy if exists "public_profiles_select" on public.public_profiles;
create policy "public_profiles_select"
  on public.public_profiles
  for select
  to anon, authenticated
  using (
    coalesce(((select auth.jwt()) ->> 'iss'), '') = (select public._firebase_issuer())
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
    coalesce(((select auth.jwt()) ->> 'iss'), '') = (select public._firebase_issuer())
    and coalesce(((select auth.jwt()) ->> 'sub'), '') = user_id
  );

drop policy if exists "public_profiles_update_owner" on public.public_profiles;
create policy "public_profiles_update_owner"
  on public.public_profiles
  for update
  to anon, authenticated
  using (
    coalesce(((select auth.jwt()) ->> 'iss'), '') = (select public._firebase_issuer())
    and coalesce(((select auth.jwt()) ->> 'sub'), '') = user_id
  )
  with check (
    coalesce(((select auth.jwt()) ->> 'iss'), '') = (select public._firebase_issuer())
    and coalesce(((select auth.jwt()) ->> 'sub'), '') = user_id
  );

drop policy if exists "public_profiles_delete_owner" on public.public_profiles;
create policy "public_profiles_delete_owner"
  on public.public_profiles
  for delete
  to anon, authenticated
  using (
    coalesce(((select auth.jwt()) ->> 'iss'), '') = (select public._firebase_issuer())
    and coalesce(((select auth.jwt()) ->> 'sub'), '') = user_id
  );

drop policy if exists "saved_anime_owner_all" on public.saved_anime;
create policy "saved_anime_owner_all"
  on public.saved_anime
  for all
  to anon, authenticated
  using (
    coalesce(((select auth.jwt()) ->> 'iss'), '') = (select public._firebase_issuer())
    and coalesce(((select auth.jwt()) ->> 'sub'), '') = user_id
  )
  with check (
    coalesce(((select auth.jwt()) ->> 'iss'), '') = (select public._firebase_issuer())
    and coalesce(((select auth.jwt()) ->> 'sub'), '') = user_id
  );

drop policy if exists "watch_progress_owner_all" on public.watch_progress;
create policy "watch_progress_owner_all"
  on public.watch_progress
  for all
  to anon, authenticated
  using (
    coalesce(((select auth.jwt()) ->> 'iss'), '') = (select public._firebase_issuer())
    and coalesce(((select auth.jwt()) ->> 'sub'), '') = user_id
  )
  with check (
    coalesce(((select auth.jwt()) ->> 'iss'), '') = (select public._firebase_issuer())
    and coalesce(((select auth.jwt()) ->> 'sub'), '') = user_id
  );

drop policy if exists "watch_history_owner_all" on public.watch_history;
create policy "watch_history_owner_all"
  on public.watch_history
  for all
  to anon, authenticated
  using (
    coalesce(((select auth.jwt()) ->> 'iss'), '') = (select public._firebase_issuer())
    and coalesce(((select auth.jwt()) ->> 'sub'), '') = user_id
  )
  with check (
    coalesce(((select auth.jwt()) ->> 'iss'), '') = (select public._firebase_issuer())
    and coalesce(((select auth.jwt()) ->> 'sub'), '') = user_id
  );

-- 4. Aggregate profile stats columns on public.user_stats + backfill.
alter table public.user_stats
  add column if not exists total_watch_minutes integer not null default 0
    check (total_watch_minutes >= 0 and total_watch_minutes <= 10000000),
  add column if not exists watched_count integer not null default 0
    check (watched_count >= 0 and watched_count <= 1000000),
  add column if not exists genre_counts jsonb not null default '{}'::jsonb
    check (jsonb_typeof(genre_counts) = 'object'),
  add column if not exists favorite_genre text
    check (favorite_genre is null or char_length(favorite_genre) <= 64);

update public.user_stats s
set
  total_watch_minutes = greatest(
    s.total_watch_minutes,
    coalesce((
      select least(10000000, sum(a.minutes_watched))::integer
      from public.user_daily_activity a
      where a.user_id = s.user_id
    ), 0)
  ),
  watched_count = greatest(
    s.watched_count,
    coalesce((
      select least(1000000, count(*))::integer
      from public.user_episode_xp_receipts r
      where r.user_id = s.user_id
    ), 0)
  );

create or replace function public.get_my_profile_stats(p_uid text)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_row public.user_stats;
begin
  perform public.require_watch_identity(p_uid);
  select * into v_row from public.user_stats where user_id = p_uid;
  if not found then
    return jsonb_build_object(
      'uid', p_uid,
      'total_watch_minutes', 0,
      'watched_count', 0,
      'genre_counts', '{}'::jsonb,
      'favorite_genre', null,
      'updated_at', null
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
end;
$$;

revoke all on function public.get_my_profile_stats(text) from public;
grant execute on function public.get_my_profile_stats(text) to anon, authenticated;

create or replace function public.record_watched_genres(p_uid text, p_genres text[])
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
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
        v_counts,
        array[v_genre],
        to_jsonb(least(2000000000::bigint, v_cur + 1)),
        true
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
  from top_genres
  where cnt > 0;

  update public.user_stats
  set genre_counts = coalesce(v_bounded, '{}'::jsonb),
      favorite_genre = v_fav,
      updated_at = now()
  where user_id = p_uid;

  return jsonb_build_object(
    'favorite_genre', v_fav,
    'genre_counts', coalesce(v_bounded, '{}'::jsonb)
  );
end;
$$;

revoke all on function public.record_watched_genres(text, text[]) from public;
grant execute on function public.record_watched_genres(text, text[]) to anon, authenticated;

-- 5. Once-only, deadlock-safe watch migration claim and tightened history import.
create or replace function public.claim_watch_migration(
  p_uid text,
  p_wants_import boolean default false
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_has_data boolean;
  v_status text;
  v_row public.watch_migrations;
begin
  perform public.require_watch_identity(p_uid);

  select * into v_row
  from public.watch_migrations
  where user_id = p_uid
  for update;

  if not found then
    v_has_data :=
      exists (select 1 from public.saved_anime where user_id = p_uid)
      or exists (select 1 from public.watch_progress where user_id = p_uid)
      or exists (select 1 from public.watch_history where user_id = p_uid);

    v_status := case
      when coalesce(p_wants_import, false) and not v_has_data then 'importing'
      else 'ready'
    end;

    insert into public.watch_migrations (user_id, status, cursors, imported, finished)
    values (p_uid, v_status, '{}'::jsonb, '{}'::jsonb, '{}'::text[])
    on conflict (user_id) do nothing;

    select * into v_row
    from public.watch_migrations
    where user_id = p_uid;
  end if;

  return to_jsonb(v_row);
end;
$$;

revoke all on function public.claim_watch_migration(text, boolean) from public;
grant execute on function public.claim_watch_migration(text, boolean) to anon, authenticated;

create or replace function public.import_watch_page(
  p_uid text, p_collection text, p_cursor text, p_next_cursor text, p_done boolean, p_rows jsonb
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  migration public.watch_migrations;
  inserted integer;
  v_hist_min integer := 0;
  v_hist_cnt integer := 0;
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
  if p_rows is null or jsonb_typeof(p_rows) <> 'array' or jsonb_array_length(p_rows) > 100
    or p_done is null or (not p_done and (p_next_cursor is null or p_next_cursor = p_cursor or p_rows = '[]')) then
    raise invalid_parameter_value using message = 'Invalid watch migration page';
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
    where r.watched_minutes is null
       or r.watched_minutes < 0
       or r.watched_minutes > 1440
       or r.watched_at is null
       or r.watched_at > now()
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
    imported = m.imported || jsonb_build_object(p_collection, coalesce((m.imported->>p_collection)::integer, 0) + inserted),
    finished = case when p_done then array_append(m.finished, p_collection) else m.finished end,
    status = case when p_done and cardinality(m.finished) = 2 then 'ready' else m.status end
  where m.user_id = p_uid returning * into migration;

  if p_done and migration.status = 'ready' then
    perform public._ensure_and_sync_user_stats(p_uid);
    select
      coalesce(sum(least(1440, greatest(0, h.watched_minutes))), 0)::integer,
      coalesce(count(*), 0)::integer
    into v_hist_min, v_hist_cnt
    from public.watch_history h
    where h.user_id = p_uid;

    update public.user_stats
    set total_watch_minutes = least(10000000, greatest(total_watch_minutes, v_hist_min)),
        watched_count = least(1000000, greatest(watched_count, v_hist_cnt)),
        updated_at = now()
    where user_id = p_uid;
  end if;

  return to_jsonb(migration);
end $$;

revoke all on function public.import_watch_page(text, text, text, text, boolean, jsonb) from public;
grant execute on function public.import_watch_page(text, text, text, text, boolean, jsonb) to anon, authenticated;

-- 6. Update _apply_watch_activity to track total_watch_minutes and watched_count.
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
  v_m record;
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
      select 1
      from public.user_daily_activity
      where user_id = p_uid and activity_date = v_yesterday and status = 'freeze'
    ) into v_has_freeze;

    if v_stats.last_lit_date_wib = v_yesterday or v_has_freeze then
      v_stats.current_streak := v_stats.current_streak + 1;
    else
      v_stats.current_streak := 1;
    end if;

    v_stats.last_lit_date_wib := v_today;
    v_stats.longest_streak := greatest(v_stats.longest_streak, v_stats.current_streak);

    for v_m in
      select * from (
        values
          (7, 100),
          (14, 250),
          (30, 600),
          (60, 1200),
          (100, 2500),
          (180, 4000),
          (365, 10000)
      ) as milestones(days, xp_reward)
    loop
      if v_stats.current_streak >= v_m.days
        and not (v_m.days = any(v_stats.claimed_milestones))
      then
        v_stats.claimed_milestones := array_append(v_stats.claimed_milestones, v_m.days);
        v_new_milestones := array_append(v_new_milestones, v_m.days);
        v_xp_milestone := v_xp_milestone + v_m.xp_reward;
        v_daily.xp_bonus := v_daily.xp_bonus + v_m.xp_reward;
      end if;
    end loop;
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

revoke all on function public._apply_watch_activity(text, integer, text, integer, boolean, boolean) from public, anon, authenticated;

-- 7. Slim response helper and p_slim opt-in (backward-compatible default = false).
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

revoke all on function public._slim_streak_json(jsonb) from public, anon, authenticated;

drop function if exists public.record_watch_minutes(text, integer);
create or replace function public.record_watch_minutes(
  p_uid text,
  p_delta_minutes integer,
  p_slim boolean default false
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_res jsonb;
begin
  perform public.require_watch_identity(p_uid);
  v_res := public._apply_watch_activity(
    p_uid,
    least(5, greatest(0, coalesce(p_delta_minutes, 0))),
    null,
    null,
    false,
    true
  );
  if coalesce(p_slim, false) then
    return public._slim_streak_json(v_res);
  end if;
  return v_res;
end;
$$;

revoke all on function public.record_watch_minutes(text, integer, boolean) from public;
grant execute on function public.record_watch_minutes(text, integer, boolean) to anon, authenticated;

drop function if exists public.record_nobar_activity(text, integer, text, boolean);
create or replace function public.record_nobar_activity(
  p_uid text,
  p_delta_minutes integer,
  p_room_code text,
  p_is_host boolean default false,
  p_slim boolean default false
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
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
    p_uid,
    least(5, greatest(0, coalesce(p_delta_minutes, 0))),
    null,
    null,
    false,
    false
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
      )
      values (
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
end;
$function$;

revoke all on function public.record_nobar_activity(text, integer, text, boolean, boolean) from public;
grant execute on function public.record_nobar_activity(text, integer, text, boolean, boolean) to anon, authenticated;

-- Optional p_slim on save_watch_checkpoint keeps legacy v1.1.0-beta.2 apps compatible.
drop function if exists public.save_watch_checkpoint(text, bigint, jsonb);
create or replace function public.save_watch_checkpoint(
  p_uid text,
  p_expected_revision bigint,
  p_entry jsonb,
  p_slim boolean default false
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

revoke all on function public.save_watch_checkpoint(text, bigint, jsonb, boolean) from public;
grant execute on function public.save_watch_checkpoint(text, bigint, jsonb, boolean) to anon, authenticated;

commit;
