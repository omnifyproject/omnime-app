-- Close Batch P0 security gaps and align cumulative migrations with schema_all.sql.

begin;

-- 1. Gate legacy Firestore migration behind an explicit server-side time window (default closed).
alter table public.app_auth_config
  add column if not exists legacy_import_until timestamptz;

update public.app_auth_config
set legacy_import_until = null
where id = 1;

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
  v_import_open boolean;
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
    imported = m.imported || jsonb_build_object(p_collection, v_existing_imported + inserted),
    finished = case when p_done then array_append(m.finished, p_collection) else m.finished end,
    status = case when p_done and cardinality(m.finished) = 2 then 'ready' else m.status end
  where m.user_id = p_uid returning * into migration;

  if p_done and migration.status = 'ready' then
    -- Backdate imported receipts before the current WIB week so legacy rows never claim weekly missions.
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
    from public.watch_history h
    where h.user_id = p_uid;

    update public.user_stats
    set total_watch_minutes = least(10000000::bigint, greatest(total_watch_minutes::bigint, v_hist_min))::integer,
        watched_count = least(1000000::bigint, greatest(watched_count::bigint, v_hist_cnt))::integer,
        updated_at = now()
    where user_id = p_uid;
  end if;

  return to_jsonb(migration);
end $$;

revoke all on function public.import_watch_page(text, text, text, text, boolean, jsonb) from public;
grant execute on function public.import_watch_page(text, text, text, text, boolean, jsonb) to anon, authenticated;

-- 2. Block delete+insert banner_blocked bypass, allow service_role REST moderation, and mask moderated URLs.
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
      if char_length(poster) > 512 or poster not like 'https://%' or poster ~ '\s' or poster ~ '[[:cntrl:]]' then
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

revoke all on function public.validate_public_profile() from public, anon, authenticated;

update public.public_profiles
set banner_ref = 'preset:c_3'
where banner_blocked = true and banner_ref <> 'preset:c_3';

drop policy if exists "public_profiles_delete_owner" on public.public_profiles;

-- 3. Fix once_custom_media Google avatar host check with query/fragment delimiters.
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
        or (coalesce(avatar_url, '') like 'https://%' and avatar_url !~* '^https://lh[0-9]+\.googleusercontent\.com([/?#]|$)')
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

revoke all on function public._evaluate_and_grant_missions(text) from public, anon, authenticated;

-- 4. Align cumulative migrations with schema_all.sql parity (orphan RPC, FORCE RLS, exact grants/revokes).
drop function if exists public.watch_account_ready(text);

alter table public.user_mission_claims force row level security;
alter table public.user_nobar_sessions force row level security;

revoke all on sequence public.watch_progress_revision_seq from public, anon, authenticated;

revoke all on table public.saved_anime, public.watch_progress, public.watch_history
  from public, anon, authenticated;
grant select on table public.saved_anime, public.watch_progress, public.watch_history
  to anon, authenticated;

revoke all on table public.public_profiles from public, anon, authenticated;
grant select, insert, update on table public.public_profiles to anon, authenticated;

revoke all on table public.user_stats, public.user_daily_activity, public.user_mission_claims, public.user_nobar_sessions
  from public, anon, authenticated;
grant select on table public.user_stats, public.user_daily_activity, public.user_mission_claims, public.user_nobar_sessions
  to anon, authenticated;

revoke all on table public.user_episode_xp_receipts from public, anon, authenticated;

commit;
