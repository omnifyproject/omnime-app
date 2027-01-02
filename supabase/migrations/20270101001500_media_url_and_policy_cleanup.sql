-- Fase 1: harden media URL and favorite_picks.poster_url checks, switch
-- public_profiles.is_public default to opt-in false, restrict owner read
-- policies to FOR SELECT, and extract _grant_streak_milestones helper.

begin;

alter table public.public_profiles
  alter column is_public set default false;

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

revoke all on function public._grant_streak_milestones(integer, integer[]) from public, anon, authenticated;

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

revoke all on function
  public._apply_watch_activity(text, integer, text, integer, boolean, boolean)
from public, anon, authenticated;

revoke all on function public.restore_my_streak(text) from public;
grant execute on function public.restore_my_streak(text) to anon, authenticated;

drop policy if exists "saved_anime_owner_all" on public.saved_anime;
create policy "saved_anime_owner_all"
  on public.saved_anime
  for select to anon, authenticated
  using (
    coalesce(((select auth.jwt()) ->> 'iss'), '') = (select public._firebase_issuer())
    and coalesce(((select auth.jwt()) ->> 'sub'), '') = user_id
  );

drop policy if exists "watch_progress_owner_all" on public.watch_progress;
create policy "watch_progress_owner_all"
  on public.watch_progress
  for select to anon, authenticated
  using (
    coalesce(((select auth.jwt()) ->> 'iss'), '') = (select public._firebase_issuer())
    and coalesce(((select auth.jwt()) ->> 'sub'), '') = user_id
  );

drop policy if exists "watch_history_owner_all" on public.watch_history;
create policy "watch_history_owner_all"
  on public.watch_history
  for select to anon, authenticated
  using (
    coalesce(((select auth.jwt()) ->> 'iss'), '') = (select public._firebase_issuer())
    and coalesce(((select auth.jwt()) ->> 'sub'), '') = user_id
  );

commit;
