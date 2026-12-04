-- Tiered retention for note history, replacing the flat 90-day limit.
--
-- Whenever a note gets a new version (from the snapshot trigger on notes, or
-- the app's own snapshot before a restore), that note's history is thinned:
--
--   last 24 hours        every version (already at most one per 10 minutes)
--   1 to 30 days old     the last version of each day
--   30 days to 1 year    the last version of each week
--   older than 1 year    the last version of each month
--   safety cap           at most 100 versions per note; oldest go first
--
-- There is no age limit, so a rarely edited note keeps its history for years,
-- while a constantly edited one stays bounded. Ages and buckets use edited_at
-- (when that text was last edited, the date the user sees), in UTC.
--
-- Pruning moves from snapshot_note_version into an AFTER INSERT trigger on
-- note_versions so it covers both kinds of insert. Existing versions are
-- thinned the next time their note gets a new version.

create or replace function public.snapshot_note_version()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  -- Nothing worth keeping in a brand-new, still-empty note.
  if old.title = '' and old.content in ('', '[{"insert":"\n"}]') then
    return null;
  end if;

  -- Throttle: one snapshot per note per 10 minutes.
  if exists (
    select 1 from public.note_versions v
    where v.note_id = old.id
      and v.created_at > now() - interval '10 minutes'
  ) then
    return null;
  end if;

  insert into public.note_versions (note_id, user_id, title, content, edited_at)
  values (
    old.id,
    old.user_id,
    old.title,
    old.content,
    coalesce(old.client_modified_at, old.updated_at)
  );
  return null;
end;
$$;

-- Runs as the inserting user (SECURITY INVOKER), so RLS limits it to that
-- user's own versions. Only ever touches the one note just versioned.
create or replace function public.prune_note_versions()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  -- Thin by age tier: keep the newest version in each bucket. Versions from
  -- the last 24 hours are each their own bucket, so all of them are kept.
  delete from public.note_versions v
  where v.note_id = new.note_id
    and v.id not in (
      select distinct on (bucket) id
      from (
        select
          id,
          edited_at,
          case
            when edited_at >= now() - interval '1 day'
              then 'all:' || id::text
            when edited_at >= now() - interval '30 days'
              then 'day:' || date_trunc('day', edited_at, 'UTC')::text
            when edited_at >= now() - interval '1 year'
              then 'week:' || date_trunc('week', edited_at, 'UTC')::text
            else 'month:' || date_trunc('month', edited_at, 'UTC')::text
          end as bucket
        from public.note_versions
        where note_id = new.note_id
      ) tiered
      order by bucket, edited_at desc, id
    );

  -- Safety cap: at most 100 versions per note.
  delete from public.note_versions v
  where v.note_id = new.note_id
    and v.id in (
      select id from public.note_versions
      where note_id = new.note_id
      order by edited_at desc, id
      offset 100
    );

  return null;
end;
$$;

drop trigger if exists prune_note_versions on public.note_versions;
create trigger prune_note_versions
  after insert on public.note_versions
  for each row
  execute function public.prune_note_versions();

create index if not exists note_versions_note_edited_idx
  on public.note_versions(note_id, edited_at desc);
