-- Fase 3 cleanup (P3-3): avoid evaluating missions twice per record_nobar_activity call.
drop function if exists public._apply_watch_activity(text, integer, text, integer, boolean);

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

revoke execute on function public._apply_watch_activity(text, integer, text, integer, boolean, boolean) from public, anon, authenticated;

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
            is_host = public.user_nobar_sessions.is_host or excluded.is_host,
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
