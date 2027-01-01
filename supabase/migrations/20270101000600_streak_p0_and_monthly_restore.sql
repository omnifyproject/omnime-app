-- Fase 1 (P0): Close zero-progress episode XP farming, fix stale leaderboard
-- streaks, and replace weekly auto-freeze with TikTok-style 5x/month restore.

begin;

alter table public.user_stats
  add column if not exists restores_left integer not null default 5
    check (restores_left between 0 and 5),
  add column if not exists restore_month_wib date not null default (
    date_trunc('month', (now() at time zone 'Asia/Jakarta')::date)::date
  ),
  add column if not exists recoverable_streak integer not null default 0
    check (recoverable_streak >= 0),
  add column if not exists recoverable_missed_date date;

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
  v_can_restore := (
    v_stats.restores_left > 0
    and v_recoverable > 0
  );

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

create or replace function public.restore_my_streak(p_uid text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_stats public.user_stats;
  v_today date := (now() at time zone 'Asia/Jakarta')::date;
  v_yesterday date := v_today - 1;
  v_now timestamptz := now();
  v_today_lit boolean := false;
  v_xp_milestone integer := 0;
  v_new_milestones integer[] := '{}'::integer[];
  v_m record;
begin
  perform public.require_watch_identity(p_uid);
  v_stats := public._ensure_and_sync_user_stats(p_uid);

  if v_stats.restores_left <= 0
     or v_stats.recoverable_streak <= 0
     or v_stats.recoverable_missed_date is distinct from v_yesterday then
    return public._build_streak_state_json(p_uid) || jsonb_build_object(
      'restored', false,
      'xp_gained', 0,
      'new_milestones', '[]'::jsonb
    );
  end if;

  select exists (
    select 1
    from public.user_daily_activity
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
      end if;
    end loop;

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

  return public._build_streak_state_json(p_uid) || jsonb_build_object(
    'restored', true,
    'xp_gained', v_xp_milestone,
    'new_milestones', to_jsonb(v_new_milestones)
  );
end;
$$;

revoke execute on function public._build_streak_state_json(text) from public, anon, authenticated;
revoke execute on function public._ensure_and_sync_user_stats(text) from public, anon, authenticated;
revoke execute on function public.restore_my_streak(text) from public;
grant execute on function public.restore_my_streak(text) to anon, authenticated;

-- P0-1: Grant episode completion XP only when an active watch_progress row is retired.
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

  perform public._ensure_and_sync_user_stats(p_uid);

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

  if retired is not null then
    v_streak := public._apply_watch_activity(p_uid, 0, entry.anime_id, entry.episode_number, true);
  else
    v_streak := public._build_streak_state_json(p_uid);
  end if;
  return jsonb_build_object('applied', true, 'retired_revision', retired, 'streak', v_streak);
end $$;

-- P0-2: Compute effective streak (decay to 0 when last_lit_date_wib < today - 1 WIB).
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
  v_iss text := coalesce(((select auth.jwt()) ->> 'iss'), '');
  v_sub text := coalesce(((select auth.jwt()) ->> 'sub'), '');
  v_today date := (now() at time zone 'Asia/Jakarta')::date;
  v_metric text := case when p_metric = 'level' then 'level' else 'streak' end;
  v_limit integer := least(50, greatest(1, coalesce(p_limit, 50)));
  v_entries jsonb := '[]'::jsonb;
  v_total_public integer := 0;
  v_my_rank integer := null;
  v_my_is_public boolean := false;
begin
  if v_iss not like 'https://securetoken.google.com/%' or v_sub = '' then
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
  into v_total_public, v_my_rank, v_entries;

  return jsonb_build_object(
    'metric', v_metric,
    'total_public', coalesce(v_total_public, 0),
    'my_rank', v_my_rank,
    'my_is_public', v_my_is_public,
    'entries', coalesce(v_entries, '[]'::jsonb)
  );
end;
$$;

revoke execute on function public.get_leaderboard(text, integer) from public;
grant execute on function public.get_leaderboard(text, integer) to anon, authenticated;

commit;
