-- Batch P1 hardening: clamp future watched_at in complete_watch_episode to server now().

begin;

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
  entry.watched_at := least(coalesce(entry.watched_at, now()), now());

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

revoke all on function public.complete_watch_episode(text, text, bigint, jsonb) from public;
grant execute on function public.complete_watch_episode(text, text, bigint, jsonb) to anon, authenticated;

commit;
