-- Fase 1 fixes:
-- P1-1: preserve original watch_history.watched_at when seeding user_episode_xp_receipts
--       so historical episodes do not falsely complete weekly missions.
-- P2-3: revoke PUBLIC execute on get_my_missions and record_nobar_activity before granting to anon, authenticated.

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
      min(least(now(), coalesce(h.watched_at, now())))
    from public.watch_history h
    where h.user_id = p_uid
      and h.anime_id is not null
      and char_length(h.anime_id) between 1 and 200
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

revoke all on function public.get_my_missions(text) from public;
revoke all on function public.record_nobar_activity(text, integer, text, boolean) from public;
grant execute on function public.get_my_missions(text) to anon, authenticated;
grant execute on function public.record_nobar_activity(text, integer, text, boolean) to anon, authenticated;
