begin;
insert into public.watch_migrations (user_id, status) values ('playback-test', 'ready');
select set_config('request.jwt.claims', '{"sub":"playback-test","iss":"https://securetoken.google.com/watch-fixture"}', true);

do $$
declare
  older text := '0123456789abcdef0123456789abcdef';
  newer text := '1123456789abcdef0123456789abcdef';
  progress jsonb := '{"anime_id":"show","title":"Show","episode_number":1,"episode_label":"EP 1","position_seconds":20,"duration_seconds":100}';
  completion jsonb := '{"anime_id":"show","entry_id":"show_ep_1","title":"Show","episode_number":1,"episode_label":"EP 1","watched_minutes":1,"watched_at":"2026-05-01T12:00:00Z"}';
  written bigint;
begin
  written := (public.save_watch_checkpoint('playback-test', 0, progress || jsonb_build_object('playback_id', older))->>'revision')::bigint;
  assert written is not null, 'playback checkpoint did not save';
  assert (public.complete_watch_episode('playback-test', older, null, completion)->>'retired_revision')::bigint = written,
    'outbox completion did not retire its own unacknowledged checkpoint';
  assert not (select is_active from public.watch_progress where user_id = 'playback-test' and anime_id = 'show');

  written := (public.save_watch_checkpoint('playback-test', written,
    progress || jsonb_build_object('playback_id', newer, 'previous_playback_id', older, 'episode_number', 2))->>'revision')::bigint;
  assert written is not null, 'completion prevented the following episode from saving';
  perform public.complete_watch_episode('playback-test', older, null, completion);
  assert (select episode_number = 2 and is_active from public.watch_progress where user_id = 'playback-test' and anime_id = 'show');
  assert public.save_watch_checkpoint('playback-test', written, progress || jsonb_build_object('playback_id', older)) is null,
    'a late checkpoint reopened a finished playback';
end $$;

rollback;
