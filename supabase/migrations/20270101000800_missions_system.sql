-- Sistem Misi Otomatis (Harian, Mingguan, Pencapaian, dan Nobar) untuk v1.1.0-beta.3.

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

alter table public.user_mission_claims enable row level security;
alter table public.user_nobar_sessions enable row level security;

revoke insert, update, delete, truncate
  on table public.user_mission_claims, public.user_nobar_sessions
  from anon, authenticated;

drop policy if exists user_mission_claims_select_own on public.user_mission_claims;
create policy user_mission_claims_select_own on public.user_mission_claims
  for select to anon, authenticated
  using (
    coalesce(((select auth.jwt()) ->> 'iss'), '') = 'https://securetoken.google.com/omnime-7a477'
    and ((select auth.jwt()) ->> 'sub') = user_id
  );

drop policy if exists user_nobar_sessions_select_own on public.user_nobar_sessions;
create policy user_nobar_sessions_select_own on public.user_nobar_sessions
  for select to anon, authenticated
  using (
    coalesce(((select auth.jwt()) ->> 'iss'), '') = 'https://securetoken.google.com/omnime-7a477'
    and ((select auth.jwt()) ->> 'sub') = user_id
  );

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
  where user_id = p_uid
    and activity_date >= v_week_start
    and activity_date <= v_today;

  select
    coalesce(count(*), 0)::integer,
    coalesce(count(distinct anime_id), 0)::integer
    into v_ep_week, v_titles_week
  from public.user_episode_xp_receipts
  where user_id = p_uid
    and credited_at >= v_week_start_ts
    and credited_at < v_week_end_ts;

  select
    coalesce(count(*), 0)::integer,
    coalesce(count(distinct anime_id), 0)::integer
    into v_ep_total, v_titles_total
  from public.user_episode_xp_receipts
  where user_id = p_uid;

  select coalesce(count(*), 0)::integer
    into v_saved_count
  from public.saved_anime
  where user_id = p_uid;

  select coalesce(count(*) filter (where active_minutes >= 5), 0)::integer
    into v_nobar_today
  from public.user_nobar_sessions
  where user_id = p_uid and activity_date = v_today;

  select coalesce(count(distinct room_code) filter (where active_minutes >= 5), 0)::integer
    into v_nobar_week
  from public.user_nobar_sessions
  where user_id = p_uid
    and activity_date >= v_week_start
    and activity_date <= v_today;

  select coalesce(count(*) filter (where is_host and active_minutes >= 5), 0)::integer
    into v_nobar_host_total
  from public.user_nobar_sessions
  where user_id = p_uid;

  select
    case
      when btrim(coalesce(bio, '')) <> ''
       and jsonb_array_length(coalesce(favorite_picks, '[]'::jsonb)) >= 1
      then 1 else 0
    end,
    case
      when (coalesce(banner_ref, '') like 'https://%' and coalesce(banner_blocked, false) = false)
        or (coalesce(avatar_url, '') like 'https://%' and lower(split_part(split_part(avatar_url, '://', 2), '/', 1)) not like '%googleusercontent.com')
      then 1 else 0
    end
    into v_profile_complete, v_custom_media
  from public.public_profiles
  where user_id = p_uid;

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
    set total_xp = v_stats.total_xp,
        level = v_stats.level,
        updated_at = v_now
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

revoke execute on function public._evaluate_and_grant_missions(text) from public, anon, authenticated;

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

  v_missions := public._evaluate_and_grant_missions(p_uid);
  v_mission_xp := coalesce((v_missions ->> 'xp_awarded_now')::integer, 0);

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
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_stats public.user_stats;
  v_today date := (now() at time zone 'Asia/Jakarta')::date;
  v_yesterday date := v_today - 1;
  v_now timestamptz := now();
  v_today_lit boolean := false;
  v_xp_milestone integer := 0;
  v_new_milestones integer[] := '{}'::integer[];
  v_m record;
  v_missions jsonb;
  v_mission_xp integer := 0;
begin
  perform public.require_watch_identity(p_uid);
  v_stats := public._ensure_and_sync_user_stats(p_uid);

  if v_stats.restores_left <= 0
     or v_stats.recoverable_streak <= 0
     or v_stats.recoverable_missed_date is distinct from v_yesterday then
    return public._build_streak_state_json(p_uid) || jsonb_build_object(
      'restored', false,
      'xp_gained', 0,
      'new_milestones', '[]'::jsonb,
      'completed_missions', '[]'::jsonb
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

  v_missions := public._evaluate_and_grant_missions(p_uid);
  v_mission_xp := coalesce((v_missions ->> 'xp_awarded_now')::integer, 0);

  return public._build_streak_state_json(p_uid) || jsonb_build_object(
    'restored', true,
    'xp_gained', v_xp_milestone + v_mission_xp,
    'new_milestones', to_jsonb(v_new_milestones),
    'completed_missions', coalesce(v_missions -> 'completed_missions', '[]'::jsonb)
  );
end;
$function$;

create or replace function public.get_my_missions(p_uid text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_missions jsonb;
begin
  perform public.require_watch_identity(p_uid);
  v_missions := public._evaluate_and_grant_missions(p_uid);
  return v_missions || jsonb_build_object(
    'streak', public._build_streak_state_json(p_uid)
  );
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
  v_nobar_eval jsonb;
  v_completed_all jsonb;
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
    false
  );
  v_min_credited := coalesce((v_res ->> 'minutes_credited')::integer, 0);
  v_completed_all := coalesce(v_res -> 'completed_missions', '[]'::jsonb);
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

      v_nobar_eval := public._evaluate_and_grant_missions(p_uid);
      v_completed_all := v_completed_all || coalesce(v_nobar_eval -> 'completed_missions', '[]'::jsonb);
      v_total_xp_gained := v_total_xp_gained + coalesce((v_nobar_eval ->> 'xp_awarded_now')::integer, 0);
    end if;
  end if;

  return public._build_streak_state_json(p_uid) || jsonb_build_object(
    'just_lit_today', coalesce((v_res ->> 'just_lit_today')::boolean, false),
    'xp_gained', v_total_xp_gained,
    'minutes_credited', v_min_credited,
    'episode_credited', 0,
    'new_milestones', coalesce(v_res -> 'new_milestones', '[]'::jsonb),
    'completed_missions', v_completed_all
  );
end;
$function$;

grant execute on function public.get_my_missions(text) to anon, authenticated;
grant execute on function public.record_nobar_activity(text, integer, text, boolean) to anon, authenticated;
