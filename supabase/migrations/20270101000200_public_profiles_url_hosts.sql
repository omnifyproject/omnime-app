-- Optional per-developer host allowlist for custom R2 avatars and banners.
-- Blocks arbitrary external HTTPS tracking URLs in `public_profiles`.
-- After running this migration, insert your own R2 custom domain host once:
--   update public.app_media_config
--   set allowed_media_hosts = array['media.domainkamu.com']
--   where id = 1;

begin;

create table if not exists public.app_media_config (
  id smallint primary key default 1 check (id = 1),
  allowed_media_hosts text[] not null default '{}'
);

insert into public.app_media_config (id, allowed_media_hosts)
values (1, '{}')
on conflict (id) do nothing;

alter table public.app_media_config enable row level security;
revoke all on table public.app_media_config from public, anon, authenticated;

create or replace function public.is_allowed_media_url(p_url text, p_allow_google boolean)
returns boolean
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_host text;
  v_hosts text[];
begin
  if p_url is null then
    return true;
  end if;
  if char_length(p_url) > 512 or p_url not like 'https://%' or p_url ~ '\s' then
    return false;
  end if;

  v_host := lower(split_part(split_part(substring(p_url from 9), '/', 1), '?', 1));
  if v_host = '' or v_host like '%:%' then
    return false;
  end if;

  if p_allow_google and v_host ~ '^lh[0-9]+\.googleusercontent\.com$' then
    return true;
  end if;

  select allowed_media_hosts into v_hosts from public.app_media_config where id = 1;
  return v_hosts is not null and v_host = any(v_hosts);
end;
$$;

revoke execute on function public.is_allowed_media_url(text, boolean) from public, anon, authenticated;

create or replace function public.validate_public_profile()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  item jsonb;
  k text;
  poster text;
  note_txt text;
  aid text;
  ttl text;
begin
  new.updated_at := now();

  -- Clients cannot set or clear banner_blocked (covers PostgREST authenticator and direct roles).
  if coalesce(current_setting('request.jwt.claims', true), '') <> ''
     or session_user in ('anon', 'authenticated', 'authenticator') then
    if tg_op = 'INSERT' then
      new.banner_blocked := false;
    else
      new.banner_blocked := old.banner_blocked;
    end if;
  end if;

  if not public.is_allowed_media_url(new.avatar_url, true) then
    raise exception 'avatar_url host is not allowed' using errcode = '22023';
  end if;

  if new.banner_ref !~ '^preset:[a-z0-9_]{1,40}$'
     and not public.is_allowed_media_url(new.banner_ref, false) then
    raise exception 'banner_ref host is not allowed' using errcode = '22023';
  end if;

  if jsonb_typeof(new.favorite_picks) is distinct from 'array' then
    raise exception 'favorite_picks must be a JSON array' using errcode = '22023';
  end if;

  if jsonb_array_length(new.favorite_picks) > 3 then
    raise exception 'favorite_picks accepts at most 3 items' using errcode = '22023';
  end if;

  for item in select value from jsonb_array_elements(new.favorite_picks) loop
    if jsonb_typeof(item) is distinct from 'object' then
      raise exception 'favorite_picks item must be an object' using errcode = '22023';
    end if;

    for k in select jsonb_object_keys(item) loop
      if k not in ('anime_id', 'title', 'poster_url', 'note') then
        raise exception 'unexpected key in favorite_picks: %', k using errcode = '22023';
      end if;
    end loop;

    if jsonb_typeof(item->'anime_id') is distinct from 'string' then
      raise exception 'favorite_picks.anime_id must be a string' using errcode = '22023';
    end if;
    aid := item->>'anime_id';
    if char_length(aid) < 1 or char_length(aid) > 200 then
      raise exception 'favorite_picks.anime_id length out of bounds' using errcode = '22023';
    end if;

    if jsonb_typeof(item->'title') is distinct from 'string' then
      raise exception 'favorite_picks.title must be a string' using errcode = '22023';
    end if;
    ttl := item->>'title';
    if char_length(ttl) < 1 or char_length(ttl) > 200 then
      raise exception 'favorite_picks.title length out of bounds' using errcode = '22023';
    end if;

    if item ? 'poster_url' and jsonb_typeof(item->'poster_url') <> 'null' then
      if jsonb_typeof(item->'poster_url') is distinct from 'string' then
        raise exception 'favorite_picks.poster_url must be a string or null' using errcode = '22023';
      end if;
      poster := item->>'poster_url';
      if char_length(poster) > 512 or poster not like 'https://%' or poster ~ '\s' then
        raise exception 'favorite_picks.poster_url must be a short HTTPS URL' using errcode = '22023';
      end if;
    end if;

    if item ? 'note' and jsonb_typeof(item->'note') <> 'null' then
      if jsonb_typeof(item->'note') is distinct from 'string' then
        raise exception 'favorite_picks.note must be a string or null' using errcode = '22023';
      end if;
      note_txt := item->>'note';
      if char_length(note_txt) > 120 then
        raise exception 'favorite_picks.note exceeds 120 chars' using errcode = '22023';
      end if;
    end if;
  end loop;

  return new;
end;
$$;

commit;
