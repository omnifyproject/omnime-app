-- Fase 2 (P1): Restrict user_stats RLS to owner, expose minimal public stats
-- via RPC, revoke excess table write grants, pin Firebase iss to omnime-7a477,
-- and return my_entry from get_leaderboard for ranks #51+.

begin;

-- P1-2: Remove excess default write privileges and trigger execute grants.
revoke insert, update, delete, truncate
  on table public.user_stats, public.user_daily_activity
  from anon, authenticated;

revoke execute on function public.validate_public_profile()
  from public, anon, authenticated;

-- P1-4: Pin Firebase issuer to omnime-7a477 across watch identity & RLS policies.
create or replace function public.require_watch_identity(p_uid text)
returns void
language plpgsql
stable
set search_path = ''
as $$
begin
  if p_uid is null
     or p_uid = ''
     or (auth.jwt() ->> 'sub') is distinct from p_uid
     or coalesce(auth.jwt() ->> 'iss', '') <> 'https://securetoken.google.com/omnime-7a477' then
    raise insufficient_privilege using message = 'An active watch account is required';
  end if;
end;
$$;

-- P1-1: Restrict direct SELECT on user_stats to the owner so internal fields
-- (last_minute_tick_at, restores_left, history_seeded_at, etc.) stay private.
drop policy if exists "user_stats_select" on public.user_stats;
create policy "user_stats_select"
  on public.user_stats
  for select
  to anon, authenticated
  using (
    coalesce(((select auth.jwt()) ->> 'iss'), '') = 'https://securetoken.google.com/omnime-7a477'
    and coalesce(((select auth.jwt()) ->> 'sub'), '') = user_id
  );

drop policy if exists "user_daily_activity_select_owner" on public.user_daily_activity;
create policy "user_daily_activity_select_owner"
  on public.user_daily_activity
  for select
  to anon, authenticated
  using (
    coalesce(((select auth.jwt()) ->> 'iss'), '') = 'https://securetoken.google.com/omnime-7a477'
    and coalesce(((select auth.jwt()) ->> 'sub'), '') = user_id
  );

drop policy if exists "public_profiles_select" on public.public_profiles;
create policy "public_profiles_select"
  on public.public_profiles
  for select
  to anon, authenticated
  using (
    coalesce(((select auth.jwt()) ->> 'iss'), '') = 'https://securetoken.google.com/omnime-7a477'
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
    coalesce(((select auth.jwt()) ->> 'iss'), '') = 'https://securetoken.google.com/omnime-7a477'
    and coalesce(((select auth.jwt()) ->> 'sub'), '') = user_id
  );

drop policy if exists "public_profiles_update_owner" on public.public_profiles;
create policy "public_profiles_update_owner"
  on public.public_profiles
  for update
  to anon, authenticated
  using (
    coalesce(((select auth.jwt()) ->> 'iss'), '') = 'https://securetoken.google.com/omnime-7a477'
    and coalesce(((select auth.jwt()) ->> 'sub'), '') = user_id
  )
  with check (
    coalesce(((select auth.jwt()) ->> 'iss'), '') = 'https://securetoken.google.com/omnime-7a477'
    and coalesce(((select auth.jwt()) ->> 'sub'), '') = user_id
  );

drop policy if exists "public_profiles_delete_owner" on public.public_profiles;
create policy "public_profiles_delete_owner"
  on public.public_profiles
  for delete
  to anon, authenticated
  using (
    coalesce(((select auth.jwt()) ->> 'iss'), '') = 'https://securetoken.google.com/omnime-7a477'
    and coalesce(((select auth.jwt()) ->> 'sub'), '') = user_id
  );

drop policy if exists "saved_anime_owner_all" on public.saved_anime;
create policy "saved_anime_owner_all"
  on public.saved_anime
  for all
  to anon, authenticated
  using (
    coalesce(((select auth.jwt()) ->> 'iss'), '') = 'https://securetoken.google.com/omnime-7a477'
    and coalesce(((select auth.jwt()) ->> 'sub'), '') = user_id
  )
  with check (
    coalesce(((select auth.jwt()) ->> 'iss'), '') = 'https://securetoken.google.com/omnime-7a477'
    and coalesce(((select auth.jwt()) ->> 'sub'), '') = user_id
  );

drop policy if exists "watch_progress_owner_all" on public.watch_progress;
create policy "watch_progress_owner_all"
  on public.watch_progress
  for all
  to anon, authenticated
  using (
    coalesce(((select auth.jwt()) ->> 'iss'), '') = 'https://securetoken.google.com/omnime-7a477'
    and coalesce(((select auth.jwt()) ->> 'sub'), '') = user_id
  )
  with check (
    coalesce(((select auth.jwt()) ->> 'iss'), '') = 'https://securetoken.google.com/omnime-7a477'
    and coalesce(((select auth.jwt()) ->> 'sub'), '') = user_id
  );

drop policy if exists "watch_history_owner_all" on public.watch_history;
create policy "watch_history_owner_all"
  on public.watch_history
  for all
  to anon, authenticated
  using (
    coalesce(((select auth.jwt()) ->> 'iss'), '') = 'https://securetoken.google.com/omnime-7a477'
    and coalesce(((select auth.jwt()) ->> 'sub'), '') = user_id
  )
  with check (
    coalesce(((select auth.jwt()) ->> 'iss'), '') = 'https://securetoken.google.com/omnime-7a477'
    and coalesce(((select auth.jwt()) ->> 'sub'), '') = user_id
  );

-- P1-1: Minimal public stats RPC with effective streak decay.
create or replace function public.get_public_user_stats(p_uid text)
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
  v_allowed boolean := false;
  v_row record;
begin
  if v_iss <> 'https://securetoken.google.com/omnime-7a477' or v_sub = '' then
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

revoke execute on function public.get_public_user_stats(text) from public;
grant execute on function public.get_public_user_stats(text) to anon, authenticated;

-- P1-3 + P1-4: Pin iss and return my_entry so Peringkatmu renders for ranks #51+.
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
  v_my_entry jsonb := null;
  v_my_is_public boolean := false;
begin
  if v_iss <> 'https://securetoken.google.com/omnime-7a477' or v_sub = '' then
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

revoke execute on function public.get_leaderboard(text, integer) from public;
grant execute on function public.get_leaderboard(text, integer) to anon, authenticated;

commit;
