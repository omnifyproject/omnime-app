begin;
insert into public.watch_migrations (user_id) values ('migration-account');
select set_config('request.jwt.claims', '{"sub":"migration-account","iss":"https://securetoken.google.com/watch-fixture"}', true);

do $$
declare
  rows jsonb;
  status jsonb;
  checkpoint jsonb := '{"anime_id":"early","title":"Early","episode_number":1,"episode_label":"EP 1","position_seconds":20,"duration_seconds":100}';
begin
  begin
    perform public.save_watch_checkpoint('migration-account', 0, checkpoint);
    raise exception 'writer opened before the import';
  exception when insufficient_privilege then null;
  end;

  select jsonb_agg(jsonb_build_object('anime_id', 'bookmark-' || n, 'title', 'Bookmark', 'type', 'TV',
    'status', 'Ongoing', 'genres', jsonb_build_array(), 'views', 0, 'saved_at', now()))
    into rows from generate_series(1, 100) n;
  status := public.import_watch_page('migration-account', 'saved', null, '100', false, rows);
  assert status->'cursors'->>'saved' = '100', 'cursor was not recorded';
  perform public.import_watch_page('migration-account', 'saved', null, '100', false, rows);
  assert (select count(*) = 100 from public.saved_anime where user_id = 'migration-account'), 'retry changed imported count';
  begin
    perform public.import_watch_page('migration-account', 'saved', '100', '101', true, '[{"anime_id":"invalid"}]');
    raise exception 'bad page accepted';
  exception when not_null_violation then null;
  end;
  assert public.watch_migration_state('migration-account')->'cursors'->>'saved' = '100', 'failed page advanced cursor';
  rows := jsonb_build_array(jsonb_build_object('anime_id', 'bookmark-101', 'title', 'Last bookmark',
    'type', 'TV', 'status', 'Ongoing', 'genres', jsonb_build_array(), 'views', 0, 'saved_at', now()));
  perform public.import_watch_page('migration-account', 'saved', '100', '101', true, rows);
  select jsonb_agg(checkpoint || jsonb_build_object('anime_id', 'progress-' || n, 'updated_at', now()))
    into rows from generate_series(1, 11) n;
  perform public.import_watch_page('migration-account', 'watch_progress', null, '11', true, rows);
  select jsonb_agg(jsonb_build_object('entry_id', 'history-' || n, 'anime_id', 'history', 'title', 'History',
    'episode_number', n, 'episode_label', 'EP ' || n, 'watched_minutes', 1, 'watched_at', now()))
    into rows from generate_series(1, 61) n;
  status := public.import_watch_page('migration-account', 'watch_history', null, '61', true, rows);
  assert status->>'status' = 'ready', 'data was not ready after all three collections';
  assert (select count(*) = 101 from public.saved_anime where user_id = 'migration-account'), 'lost bookmark page';
  assert (select count(*) = 11 from public.watch_progress where user_id = 'migration-account'), 'lost progress page';
  assert (select count(*) = 61 from public.watch_history where user_id = 'migration-account'), 'lost history page';
  perform public.set_watch_bookmark('migration-account', 'bookmark-101', null);
  perform public.import_watch_page('migration-account', 'saved', '100', '101', true,
    '[{"anime_id":"bookmark-101","title":"Deleted bookmark"}]');
  assert not exists(select 1 from public.saved_anime where user_id = 'migration-account' and anime_id = 'bookmark-101'),
    'another install restored a deleted bookmark';
  assert public.save_watch_checkpoint('migration-account', 0, checkpoint)->>'anime_id' = 'early',
    'writer did not open after cutover';
  update public.watch_migrations set status = 'paused' where user_id = 'migration-account';
  begin
    perform public.save_watch_checkpoint('migration-account', 0, checkpoint);
    raise exception 'paused account still accepted a checkpoint';
  exception when insufficient_privilege then null;
  end;
end $$;

set local role authenticated;
do $$ begin
  assert not has_table_privilege(current_user, 'public.saved_anime', 'INSERT'), 'legacy REST writer is still enabled';
  assert (select count(*) = 0 from public.saved_anime), 'paused copy was visible through legacy REST';
end $$;
rollback;
