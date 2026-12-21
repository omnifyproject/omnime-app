begin;
select set_config('request.jwt.claims', '{"sub":"watch-test","iss":"https://securetoken.google.com/watch-fixture"}', true);

do $$
declare
  ep1 jsonb := '{"anime_id":"title","title":"Title","episode_number":1,"episode_label":"EP 1","position_seconds":72,"duration_seconds":100}';
  ep2 jsonb := ep1 || '{"episode_number":2,"episode_label":"EP 2","position_seconds":20}';
  history jsonb := ep1 || '{"entry_id":"title_ep_1","watched_minutes":2,"watched_at":"2026-01-01T12:00:00Z"}';
  first_row jsonb;
  next_row jsonb;
  removed bigint;
begin
  if to_regclass('public.watch_migrations') is not null then
    insert into public.watch_migrations (user_id, status) values ('watch-test', 'ready');
  end if;
  first_row := public.save_watch_checkpoint('watch-test', 0, ep1);
  assert first_row->>'episode_number' = '1', 'first checkpoint missing';
  next_row := public.save_watch_checkpoint('watch-test', (first_row->>'revision')::bigint, ep2);
  assert next_row->>'episode_number' = '2', 'new checkpoint missing';
  assert public.save_watch_checkpoint('watch-test', (first_row->>'revision')::bigint, ep1) is null,
    'stale checkpoint replaced the newer row';
  removed := (public.complete_watch_episode('watch-test', 'op-ep1', (first_row->>'revision')::bigint, history)->>'retired_revision')::bigint;
  assert removed is null, 'late completion deleted episode 2';
  assert (select episode_number = 2 and is_active from public.watch_progress where user_id='watch-test' and anime_id='title'),
    'next episode was removed';
  perform public.complete_watch_episode('watch-test', 'op-ep1', (first_row->>'revision')::bigint,
    history || '{"watched_minutes":99}');
  assert (select watched_minutes = 2 from public.watch_history where user_id='watch-test' and entry_id='title_ep_1'),
    'retry replayed an acknowledged completion';
  begin
    perform public.complete_watch_episode('watch-test', 'op-bad', (next_row->>'revision')::bigint,
      ep2 || '{"entry_id":"title_ep_2","watched_minutes":-1,"watched_at":"2026-01-01T13:00:00Z"}');
    raise exception 'invalid history unexpectedly passed';
  exception when check_violation then null;
  end;
  assert (select is_active from public.watch_progress where user_id='watch-test' and anime_id='title'),
    'history failure removed progress';
  removed := (public.complete_watch_episode('watch-test', 'op-ep2', (next_row->>'revision')::bigint,
    ep2 || '{"entry_id":"title_ep_2","watched_minutes":2,"watched_at":"2026-01-01T13:00:00Z"}')->>'retired_revision')::bigint;
  assert removed = (next_row->>'revision')::bigint, 'matching progress not retired';
  assert not (select is_active from public.watch_progress where user_id='watch-test' and anime_id='title'),
    'completed progress still active';
  assert public.save_watch_checkpoint('watch-test', 0, ep1) is null, 'old first write revived retired progress';
end $$;
rollback;
