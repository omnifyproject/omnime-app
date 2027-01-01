-- Omnime Streak & Level backend (Supabase Postgres + Firebase Auth)
-- Stores lightweight numeric/date state only; zero media or image blobs.

begin;

create table if not exists public.user_stats (
  user_id text primary key check (
    char_length(user_id) between 1 and 128
    and user_id ~ '^[A-Za-z0-9_-]+$'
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
  updated_at timestamptz not null default now()
);

create index if not exists idx_user_stats_streak_rank
  on public.user_stats (current_streak desc, total_xp desc);

create index if not exists idx_user_stats_level_rank
  on public.user_stats (level desc, total_xp desc);

create table if not exists public.user_daily_activity (
  user_id text not null check (
    char_length(user_id) between 1 and 128
    and user_id ~ '^[A-Za-z0-9_-]+$'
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
    char_length(user_id) between 1 and 128
    and user_id ~ '^[A-Za-z0-9_-]+$'
  ),
  anime_id text not null check (char_length(anime_id) between 1 and 200),
  episode_number integer not null check (episode_number between 0 and 100000),
  credited_at timestamptz not null default now(),
  primary key (user_id, anime_id, episode_number)
);

-- All mutations run through security definer RPCs to enforce caps and WIB clock.
revoke all on table public.user_stats from public;
grant select on table public.user_stats to anon, authenticated;
alter table public.user_stats enable row level security;
alter table public.user_stats force row level security;

drop policy if exists "user_stats_select" on public.user_stats;
create policy "user_stats_select"
  on public.user_stats
  for select
  to anon, authenticated
  using (
    coalesce(((select auth.jwt()) ->> 'iss'), '') like 'https://securetoken.google.com/%'
    and (
      coalesce(((select auth.jwt()) ->> 'sub'), '') = user_id
      or exists (
        select 1
        from public.public_profiles p
        where p.user_id = user_stats.user_id
          and p.is_public = true
      )
    )
  );

revoke all on table public.user_daily_activity from public;
grant select on table public.user_daily_activity to anon, authenticated;
alter table public.user_daily_activity enable row level security;
alter table public.user_daily_activity force row level security;

drop policy if exists "user_daily_activity_select_owner" on public.user_daily_activity;
create policy "user_daily_activity_select_owner"
  on public.user_daily_activity
  for select
  to anon, authenticated
  using (
    coalesce(((select auth.jwt()) ->> 'iss'), '') like 'https://securetoken.google.com/%'
    and coalesce(((select auth.jwt()) ->> 'sub'), '') = user_id
  );

revoke all on table public.user_episode_xp_receipts from public, anon, authenticated;
alter table public.user_episode_xp_receipts enable row level security;
alter table public.user_episode_xp_receipts force row level security;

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
  v_week_start date := date_trunc('week', v_today)::date;
  v_today_row public.user_daily_activity;
  v_level_start bigint;
  v_week_days jsonb;
begin
  select * into v_stats from public.user_stats where user_id = p_uid;
  if not found then
    return null;
  end if;

  select * into v_today_row
  from public.user_daily_activity
  where user_id = p_uid and activity_date = v_today;

  v_level_start := public.cumulative_xp_for_level(v_stats.level);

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
    'freezes_left', v_stats.freezes_left,
    'freezes_max', 1,
    'total_xp', v_stats.total_xp,
    'level', v_stats.level,
    'level_xp', greatest(0::bigint, v_stats.total_xp - v_level_start),
    'next_level_xp', public.xp_for_next_level(v_stats.level),
    'claimed_milestones', to_jsonb(v_stats.claimed_milestones),
    'week_days', coalesce(v_week_days, '[]'::jsonb)
  );
end;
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
  v_hist_eps integer := 0;
  v_seed_xp bigint := 0;
  v_has_freeze boolean := false;
begin
  if p_uid is null or char_length(p_uid) not between 1 and 128 or p_uid !~ '^[A-Za-z0-9_-]+$' then
    raise invalid_parameter_value using message = 'Invalid user identifier';
  end if;

  insert into public.user_stats (user_id, freeze_week_start)
  values (p_uid, v_week_start)
  on conflict (user_id) do nothing;

  -- Lock row so concurrent minute ticks and completions serialize cleanly.
  select * into v_stats from public.user_stats where user_id = p_uid for update;

  if v_stats.history_seeded_at is null then
    insert into public.user_episode_xp_receipts (user_id, anime_id, episode_number)
    select distinct p_uid, left(h.anime_id, 200), least(100000, greatest(0, h.episode_number))
    from public.watch_history h
    where h.user_id = p_uid
      and h.anime_id is not null
      and char_length(h.anime_id) between 1 and 200
    on conflict do nothing;

    select count(*)::integer into v_hist_eps
    from public.user_episode_xp_receipts
    where user_id = p_uid;

    v_seed_xp := least(3000::bigint, v_hist_eps::bigint * 50::bigint);
    v_stats.total_xp := greatest(v_stats.total_xp, v_seed_xp);
    v_stats.level := public.level_from_total_xp(v_stats.total_xp);
    v_stats.history_seeded_at := now();
  end if;

  if v_week_start > v_stats.freeze_week_start then
    v_stats.freezes_left := 1;
    v_stats.freeze_week_start := v_week_start;
  end if;

  if v_stats.current_streak > 0 and v_stats.last_lit_date_wib is not null then
    if v_stats.last_lit_date_wib = v_today - 2 then
      select exists (
        select 1
        from public.user_daily_activity
        where user_id = p_uid and activity_date = v_yesterday and status = 'freeze'
      ) into v_has_freeze;

      if not v_has_freeze then
        if v_stats.freezes_left > 0 then
          v_stats.freezes_left := v_stats.freezes_left - 1;
          insert into public.user_daily_activity (user_id, activity_date, status)
          values (p_uid, v_yesterday, 'freeze')
          on conflict (user_id, activity_date) do update
            set status = 'freeze', updated_at = now()
            where user_daily_activity.status = 'pending';
        else
          v_stats.current_streak := 0;
        end if;
      end if;
    elsif v_stats.last_lit_date_wib < v_today - 2 then
      v_stats.current_streak := 0;
    end if;
  end if;

  update public.user_stats
  set total_xp = v_stats.total_xp,
      level = v_stats.level,
      current_streak = v_stats.current_streak,
      freezes_left = v_stats.freezes_left,
      freeze_week_start = v_stats.freeze_week_start,
      history_seeded_at = v_stats.history_seeded_at,
      updated_at = now()
  where user_id = p_uid
  returning * into v_stats;

  return v_stats;
end;
$$;

create or replace function public._apply_watch_activity(
  p_uid text,
  p_minutes_requested integer,
  p_anime_id text,
  p_episode_number integer,
  p_completed boolean
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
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
begin
  v_stats := public._ensure_and_sync_user_stats(p_uid);

  insert into public.user_daily_activity (user_id, activity_date)
  values (p_uid, v_today)
  on conflict (user_id, activity_date) do nothing;

  select * into v_daily
  from public.user_daily_activity
  where user_id = p_uid and activity_date = v_today
  for update;

  -- Throttle minute XP by server wall-clock elapsed time to block heartbeat spam.
  if v_req_min > 0 then
    if v_stats.last_minute_tick_at is null then
      v_elapsed_cap := 5;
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
      updated_at = v_now
  where user_id = p_uid;

  return public._build_streak_state_json(p_uid) || jsonb_build_object(
    'just_lit_today', v_just_lit,
    'xp_gained', v_xp_total,
    'minutes_credited', v_min_credited,
    'episode_credited', v_ep_credited,
    'new_milestones', to_jsonb(v_new_milestones)
  );
end;
$$;

revoke execute on function public._build_streak_state_json(text) from public, anon, authenticated;
revoke execute on function public._ensure_and_sync_user_stats(text) from public, anon, authenticated;
revoke execute on function public._apply_watch_activity(text, integer, text, integer, boolean) from public, anon, authenticated;

create or replace function public.get_my_streak_state(p_uid text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform public.require_watch_identity(p_uid);
  perform public._ensure_and_sync_user_stats(p_uid);
  return public._build_streak_state_json(p_uid);
end;
$$;

create or replace function public.record_watch_minutes(p_uid text, p_delta_minutes integer)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform public.require_watch_identity(p_uid);
  return public._apply_watch_activity(
    p_uid,
    least(5, greatest(0, coalesce(p_delta_minutes, 0))),
    null,
    null,
    false
  );
end;
$$;

revoke execute on function public.get_my_streak_state(text) from public;
revoke execute on function public.record_watch_minutes(text, integer) from public;
grant execute on function public.get_my_streak_state(text) to anon, authenticated;
grant execute on function public.record_watch_minutes(text, integer) to anon, authenticated;

-- Hook complete_watch_episode so completion XP and streak update atomically without trusting client minutes.
create or replace function public.complete_watch_episode(
  p_uid text, p_operation_id text, p_expected_revision bigint, p_entry jsonb
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  entry public.watch_history;
  retired bigint;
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
  entry := jsonb_populate_record(null::public.watch_history, p_entry);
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
    select revision from public.watch_progress
    where user_id = p_uid and anime_id = entry.anime_id and episode_number = entry.episode_number
      and (revision = p_expected_revision or playback_id = p_operation_id) and is_active
    for update
  )
  update public.watch_progress as p set is_active = false, position_seconds = 0,
    revision = nextval('public.watch_progress_revision_seq')
  from target where p.user_id = p_uid and p.anime_id = entry.anime_id and p.revision = target.revision
  returning target.revision into retired;
  update public.watch_completion_receipts set retired_revision = retired
    where user_id = p_uid and operation_id = p_operation_id;

  v_streak := public._apply_watch_activity(p_uid, 0, entry.anime_id, entry.episode_number, true);
  return jsonb_build_object('applied', true, 'retired_revision', retired, 'streak', v_streak);
end $$;

commit;
