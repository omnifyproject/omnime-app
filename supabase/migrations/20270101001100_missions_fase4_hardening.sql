-- Fase 4 hardening:
-- P2-2: require retired watch_progress checkpoint >= 70% of duration (>= 60s) to credit episode XP/missions.
-- P3-2: require watched_minutes >= 5 and valid watched_at <= now() when seeding watch_history receipts.
-- P2-1 (safe server guard): prevent upgrading an existing guest Nobar row to is_host = true.
-- Grant hygiene: revoke TRUNCATE on watch tables from authenticated.

create or replace function public.complete_watch_episode(
  p_uid text,
  p_operation_id text,
  p_expected_revision bigint,
  p_entry jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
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

create or replace function public._ensure_and_sync_user_stats(p_uid text)
returns public.user_stats
language plpgsql
security definer
set search_path = ''
as $function$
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
$function$;

create or replace function public.record_nobar_activity(
  p_uid text,
  p_delta_minutes integer,
  p_room_code text,
  p_is_host boolean default false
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

  return public._build_streak_state_json(p_uid) || jsonb_build_object(
    'just_lit_today', coalesce((v_res ->> 'just_lit_today')::boolean, false),
    'xp_gained', v_total_xp_gained,
    'minutes_credited', v_min_credited,
    'episode_credited', 0,
    'new_milestones', coalesce(v_res -> 'new_milestones', '[]'::jsonb),
    'completed_missions', coalesce(v_eval -> 'completed_missions', '[]'::jsonb)
  );
end;
$function$;

revoke all on function public.record_nobar_activity(text, integer, text, boolean) from public;
grant execute on function public.record_nobar_activity(text, integer, text, boolean) to anon, authenticated;

revoke truncate on table public.saved_anime, public.watch_history, public.watch_progress from authenticated;
