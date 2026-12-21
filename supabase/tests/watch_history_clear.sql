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

rollback;
