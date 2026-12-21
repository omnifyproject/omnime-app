begin;

create table if not exists public.watch_migrations (
  user_id text primary key,
  status text not null default 'importing' check (status in ('importing', 'ready', 'paused')),
  cursors jsonb not null default '{}',
  imported jsonb not null default '{}',
  finished text[] not null default '{}'
);
alter table public.watch_migrations enable row level security;
revoke all on public.watch_migrations from public, anon, authenticated;

create or replace function public.require_watch_identity(p_uid text)
returns void language plpgsql stable set search_path = '' as $$
begin
  if p_uid is null or p_uid = '' or (auth.jwt()->>'sub') is distinct from p_uid
    or coalesce(auth.jwt()->>'iss', '') not like 'https://securetoken.google.com/%' then
    raise insufficient_privilege using message = 'An active watch account is required';
  end if;
end $$;
revoke execute on function public.require_watch_identity(text) from public, anon, authenticated;

create or replace function public.watch_account_ready(p_uid text)
returns boolean language sql stable security definer set search_path = '' as $$
  select p_uid = (auth.jwt()->>'sub') and exists (
    select 1 from public.watch_migrations where user_id = p_uid and status = 'ready'
  )
$$;
revoke execute on function public.watch_account_ready(text) from public;
grant execute on function public.watch_account_ready(text) to anon, authenticated;

create or replace function public.require_watch_owner(p_uid text)
returns void language plpgsql set search_path = '' as $$
begin
  perform public.require_watch_identity(p_uid);
  -- Serialize the receipt check with checkpoint writes, including first inserts.
  perform 1 from public.watch_migrations where user_id = p_uid and status = 'ready' for update;
  if not found then
    raise insufficient_privilege using message = 'Watch data is not ready for writes';
  end if;
end $$;

create or replace function public.watch_playback_state(p_uid text, p_anime_id text)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  perform public.require_watch_owner(p_uid);
  return jsonb_build_object(
    'history_generation', public.watch_history_generation(p_uid),
    'revision', coalesce((select revision from public.watch_progress
                           where user_id = p_uid and anime_id = p_anime_id), 0)
  );
end $$;
revoke execute on function public.watch_playback_state(text, text) from public;
grant execute on function public.watch_playback_state(text, text) to anon, authenticated;

create or replace function public.watch_migration_state(p_uid text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  perform public.require_watch_identity(p_uid);
  return (select to_jsonb(m) from public.watch_migrations m where m.user_id = p_uid);
end $$;

create or replace function public.import_watch_page(
  p_uid text, p_collection text, p_cursor text, p_next_cursor text, p_done boolean, p_rows jsonb
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  migration public.watch_migrations;
  inserted integer;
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
  if p_rows is null or jsonb_typeof(p_rows) <> 'array' or jsonb_array_length(p_rows) > 100
    or p_done is null or (not p_done and (p_next_cursor is null or p_next_cursor = p_cursor or p_rows = '[]')) then
    raise invalid_parameter_value using message = 'Invalid watch migration page';
  end if;
  if migration.cursors = '{}' and migration.finished = '{}' and (
    exists (select 1 from public.saved_anime where user_id = p_uid) or
    exists (select 1 from public.watch_progress where user_id = p_uid) or
    exists (select 1 from public.watch_history where user_id = p_uid)
  ) then
    raise invalid_parameter_value using message = 'Existing Supabase data requires reconciliation before import';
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
    imported = m.imported || jsonb_build_object(p_collection, coalesce((m.imported->>p_collection)::integer, 0) + inserted),
    finished = case when p_done then array_append(m.finished, p_collection) else m.finished end,
    status = case when p_done and cardinality(m.finished) = 2 then 'ready' else m.status end
  where m.user_id = p_uid returning * into migration;
  return to_jsonb(migration);
end $$;

create or replace function public.set_watch_bookmark(p_uid text, p_anime_id text, p_entry jsonb)
returns void language plpgsql security definer set search_path = '' as $$
declare
  entry public.saved_anime;
begin
  perform public.require_watch_owner(p_uid);
  if p_entry is null then
    delete from public.saved_anime where user_id = p_uid and anime_id = p_anime_id;
    return;
  end if;
  entry := jsonb_populate_record(null::public.saved_anime, p_entry);
  insert into public.saved_anime (user_id, anime_id, title, poster_url, type, status, rating,
    genres, views, current_episode, saved_at)
  values (p_uid, p_anime_id, entry.title, entry.poster_url, entry.type, entry.status, entry.rating,
    entry.genres, entry.views, entry.current_episode, now())
  on conflict (user_id, anime_id) do update set title = excluded.title, poster_url = excluded.poster_url,
    type = excluded.type, status = excluded.status, rating = excluded.rating, genres = excluded.genres,
    views = excluded.views, current_episode = excluded.current_episode, saved_at = excluded.saved_at;
end $$;

create or replace function public.clear_watch_collection(p_uid text, p_collection text)
returns void language plpgsql security definer set search_path = '' as $$
begin
  perform public.require_watch_owner(p_uid);
  case p_collection
    when 'saved' then delete from public.saved_anime where user_id = p_uid;
    when 'history' then
      insert into public.watch_history_epochs as epoch (user_id, generation) values (p_uid, 1)
      on conflict (user_id) do update set generation = epoch.generation + 1;
      delete from public.watch_progress where user_id = p_uid;
      delete from public.watch_history where user_id = p_uid;
    else raise invalid_parameter_value using message = 'Unknown watch collection';
  end case;
end $$;

revoke execute on function public.watch_migration_state(text),
  public.import_watch_page(text, text, text, text, boolean, jsonb),
  public.set_watch_bookmark(text, text, jsonb), public.clear_watch_collection(text, text) from public;
grant execute on function public.watch_migration_state(text),
  public.import_watch_page(text, text, text, text, boolean, jsonb),
  public.set_watch_bookmark(text, text, jsonb), public.clear_watch_collection(text, text) to anon, authenticated;

revoke insert, update, delete on public.saved_anime, public.watch_progress, public.watch_history
  from public, anon, authenticated;
revoke usage on sequence public.watch_progress_revision_seq from anon, authenticated;

create policy watch_ready_saved on public.saved_anime as restrictive for select to anon, authenticated
  using ((select public.watch_account_ready(auth.jwt()->>'sub')));
create policy watch_ready_progress on public.watch_progress as restrictive for select to anon, authenticated
  using ((select public.watch_account_ready(auth.jwt()->>'sub')));
create policy watch_ready_history on public.watch_history as restrictive for select to anon, authenticated
  using ((select public.watch_account_ready(auth.jwt()->>'sub')));

commit;
