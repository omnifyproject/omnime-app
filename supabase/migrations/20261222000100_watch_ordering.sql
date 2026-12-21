begin;

create sequence if not exists public.watch_progress_revision_seq;
alter table public.watch_progress
  add column if not exists revision bigint not null default nextval('public.watch_progress_revision_seq'),
  add column if not exists is_active boolean not null default true,
  add column if not exists playback_id text;
-- Legacy imports use the table default until the cutover migration replaces them.
grant usage on sequence public.watch_progress_revision_seq to anon, authenticated;

create table if not exists public.watch_completion_receipts (
  user_id text not null,
  operation_id text not null check (char_length(operation_id) between 1 and 80),
  retired_revision bigint,
  primary key (user_id, operation_id)
);
alter table public.watch_completion_receipts enable row level security;
revoke all on public.watch_completion_receipts from public, anon, authenticated;

create table if not exists public.watch_history_epochs (
  user_id text primary key,
  generation bigint not null check (generation >= 0)
);
alter table public.watch_history_epochs enable row level security;
revoke all on public.watch_history_epochs from public, anon, authenticated;

create or replace function public.watch_history_generation(p_uid text)
returns bigint language sql stable set search_path = '' as $$
  select coalesce((select generation from public.watch_history_epochs where user_id = p_uid), 0)
$$;
revoke execute on function public.watch_history_generation(text) from public, anon, authenticated;

create or replace function public.require_watch_owner(p_uid text)
returns void language plpgsql stable set search_path = '' as $$
begin
  if p_uid is null or p_uid = '' or (auth.jwt()->>'sub') is distinct from p_uid
    or coalesce(auth.jwt()->>'iss', '') not like 'https://securetoken.google.com/%' then
    raise insufficient_privilege using message = 'An active watch account is required';
  end if;
end $$;
revoke execute on function public.require_watch_owner(text) from public, anon, authenticated;

create or replace function public.save_watch_checkpoint(
  p_uid text, p_expected_revision bigint, p_entry jsonb
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  entry public.watch_progress;
  saved public.watch_progress;
  playback text := p_entry->>'playback_id';
begin
  perform public.require_watch_owner(p_uid);
  if coalesce((p_entry->>'history_generation')::bigint, 0) <> public.watch_history_generation(p_uid) then
    return null;
  end if;
  entry := jsonb_populate_record(null::public.watch_progress, p_entry);
  if exists (select 1 from public.watch_completion_receipts
             where user_id = p_uid and operation_id = playback) then
    return null;
  end if;
  if p_expected_revision = 0 then
    insert into public.watch_progress (
      user_id, anime_id, title, poster_url, banner_url,
      episode_number, episode_label, position_seconds, duration_seconds, playback_id
    ) values (
      p_uid, entry.anime_id, entry.title, entry.poster_url, entry.banner_url,
      entry.episode_number, entry.episode_label, entry.position_seconds, entry.duration_seconds, playback
    ) on conflict (user_id, anime_id) do nothing returning * into saved;
  end if;
  if saved.anime_id is null then
    update public.watch_progress p set title = entry.title, poster_url = entry.poster_url,
      banner_url = entry.banner_url, episode_number = entry.episode_number,
      episode_label = entry.episode_label, position_seconds = entry.position_seconds,
      duration_seconds = entry.duration_seconds, updated_at = now(),
      revision = nextval('public.watch_progress_revision_seq'), is_active = true, playback_id = playback
    where p.user_id = p_uid and p.anime_id = entry.anime_id
      and (p.revision = p_expected_revision or (
        p.playback_id = p_entry->>'previous_playback_id' and p.episode_number <> entry.episode_number
      ))
    returning * into saved;
  end if;
  return case when saved.anime_id is null then null else to_jsonb(saved) end;
end $$;

create or replace function public.complete_watch_episode(
  p_uid text, p_operation_id text, p_expected_revision bigint, p_entry jsonb
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  entry public.watch_history;
  retired bigint;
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
  entry := jsonb_populate_record(null::public.watch_history, p_entry);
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

  -- Keep a revision after retiring the resume row so an old write cannot recreate it.
  with target as (
    select revision from public.watch_progress
    where user_id = p_uid and anime_id = entry.anime_id and episode_number = entry.episode_number
      and (revision = p_expected_revision or playback_id = p_operation_id) and is_active
    for update
  )
  update public.watch_progress as p set is_active = false, position_seconds = 0,
    revision = nextval('public.watch_progress_revision_seq')
  from target where p.user_id = p_uid and p.anime_id = entry.anime_id and p.revision = target.revision
  returning target.revision into retired;
  update public.watch_completion_receipts set retired_revision = retired
    where user_id = p_uid and operation_id = p_operation_id;
  return jsonb_build_object('applied', true, 'retired_revision', retired);
end $$;

revoke execute on function public.save_watch_checkpoint(text, bigint, jsonb) from public;
revoke execute on function public.complete_watch_episode(text, text, bigint, jsonb) from public;
grant execute on function public.save_watch_checkpoint(text, bigint, jsonb) to anon, authenticated;
grant execute on function public.complete_watch_episode(text, text, bigint, jsonb) to anon, authenticated;
commit;
