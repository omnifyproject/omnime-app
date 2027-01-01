-- Omnime Leaderboard RPC (Supabase Postgres + Firebase Auth)
-- Exposes only public profiles (`is_public = true`) and masks blocked banners.

begin;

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

  with ranked as (
    select
      row_number() over (
        order by
          case when v_metric = 'streak' then coalesce(s.current_streak, 0) else coalesce(s.level, 1) end desc,
          coalesce(s.total_xp, 0) desc,
          p.user_id asc
      )::integer as rank_pos,
      p.user_id,
      p.display_name,
      p.avatar_url,
      case when p.banner_blocked then 'preset:c_3' else p.banner_ref end as banner_ref,
      coalesce(s.current_streak, 0)::integer as current_streak,
      coalesce(s.longest_streak, 0)::integer as longest_streak,
      coalesce(s.level, 1)::integer as level,
      coalesce(s.total_xp, 0)::bigint as total_xp,
      (p.user_id = v_sub) as is_current_user
    from public.public_profiles p
    left join public.user_stats s on s.user_id = p.user_id
    where p.is_public = true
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
