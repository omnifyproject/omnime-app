begin;
insert into public.watch_migrations (user_id, status) values ('history-test', 'ready');
select set_config('request.jwt.claims', '{"sub":"history-test","iss":"https://securetoken.google.com/watch-fixture"}', true);

do $$
declare
  completion jsonb := '{"anime_id":"show","entry_id":"show_ep_1","title":"Show","episode_number":1,"episode_label":"EP 1","watched_minutes":1,"watched_at":"2026-05-01T12:00:00Z","history_generation":0}';
begin
  perform public.clear_watch_collection('history-test', 'history');
  assert not (public.complete_watch_episode('history-test', 'played-before-clear', null, completion)->>'applied')::boolean;
  assert public.save_watch_checkpoint('history-test', 0,
    '{"anime_id":"show","title":"Show","episode_number":1,"episode_label":"EP 1","position_seconds":20,"duration_seconds":100,"history_generation":0}') is null,
    'old playback restored cleared resume progress';
  assert not exists (select 1 from public.watch_history where user_id = 'history-test'),
    'offline completion restored cleared history';
  perform public.complete_watch_episode('history-test', 'played-after-clear', null,
    completion || '{"history_generation":1}');
  assert (select count(*) from public.watch_history where user_id = 'history-test') = 1,
    'fresh playback must still create history after a clear';
end $$;

create function pg_temp.reject_history_delete() returns trigger language plpgsql as $$
begin
  raise exception 'fixture: history delete failed';
end $$;

do $$
declare
  progress jsonb := '{"anime_id":"atomic-show","title":"Show","episode_number":1,"episode_label":"EP 1","position_seconds":20,"duration_seconds":100,"history_generation":1}';
  event jsonb := '{"anime_id":"atomic-show","entry_id":"atomic-show_ep_1","title":"Show","episode_number":1,"episode_label":"EP 1","watched_minutes":1,"watched_at":"2026-05-01T12:00:00Z","history_generation":1}';
begin
  perform public.save_watch_checkpoint('history-test', 0, progress);
  perform public.complete_watch_episode('history-test', 'atomic-completion', null, event);
  create trigger reject_history_delete before delete on public.watch_history
    for each row execute function pg_temp.reject_history_delete();
  begin
    perform public.clear_watch_collection('history-test', 'history');
    raise exception 'fixture was not exercised';
  exception when raise_exception then
    if sqlerrm <> 'fixture: history delete failed' then raise; end if;
  end;
  assert exists (select 1 from public.watch_progress where user_id = 'history-test' and anime_id = 'atomic-show'),
    'checkpoint deletion survived the failed clear';
  assert exists (select 1 from public.watch_history where user_id = 'history-test' and entry_id = 'atomic-show_ep_1'),
    'history deletion survived the failed clear';
  assert (public.watch_playback_state('history-test', 'atomic-show')->>'history_generation')::int = 1,
    'failed clear advanced the history generation';
  drop trigger reject_history_delete on public.watch_history;
  perform public.clear_watch_collection('history-test', 'history');
  assert not exists (select 1 from public.watch_progress where user_id = 'history-test');
  assert not exists (select 1 from public.watch_history where user_id = 'history-test');
end $$;

rollback;
