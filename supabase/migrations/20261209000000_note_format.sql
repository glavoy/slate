-- Markdown notes.
--
-- notes gains:
--   format  'rich'      content is a Quill Delta as JSON (every note until now)
--           'markdown'  content is raw Markdown source
--           Content and format always change together: the client pushes the
--           whole row with a compare-and-swap on version.
--
-- note_versions gains:
--   format  the format of that version's content, so a restore brings back
--           both the text and the format.
--   kind    'auto'        taken by snapshot_note_version as the note is edited
--           'restore'     saved by the app just before a restore
--           'conversion'  the note just before its format changed: saved by
--                         the app when converting (queued while offline) and
--                         by the trigger when the conversion reaches the
--                         server.
--
-- Converting is lossy (each format has things the other can't show), so the
-- version from before a conversion is the only full copy of what was dropped:
--   * a format change skips the 10-minute snapshot throttle, and
--   * conversion versions are exempt from tier thinning. They still count
--     toward the 100-version cap, so they too go eventually (oldest first).
-- The trigger also skips a snapshot identical to a version saved in the last
-- day, so the app's own pre-conversion snapshot isn't duplicated.
--
-- Push this before running a client that sends format.

alter table public.notes
  add column if not exists format text not null default 'rich';
alter table public.notes drop constraint if exists notes_format_check;
alter table public.notes
  add constraint notes_format_check check (format in ('rich', 'markdown'));

alter table public.note_versions
  add column if not exists format text not null default 'rich',
  add column if not exists kind text not null default 'auto';
alter table public.note_versions
  drop constraint if exists note_versions_format_check;
alter table public.note_versions
  add constraint note_versions_format_check
  check (format in ('rich', 'markdown'));
alter table public.note_versions
  drop constraint if exists note_versions_kind_check;
alter table public.note_versions
  add constraint note_versions_kind_check
  check (kind in ('auto', 'restore', 'conversion'));

create or replace function public.snapshot_note_version()
returns trigger
language plpgsql
set search_path = ''
as $$
declare
  converting boolean := old.format is distinct from new.format;
begin
  -- Nothing worth keeping in a brand-new, still-empty note.
  if old.title = '' and old.content in ('', '[{"insert":"\n"}]') then
    return null;
  end if;

  -- Throttle: one snapshot per note per 10 minutes, except right before a
  -- format conversion.
  if not converting and exists (
    select 1 from public.note_versions v
    where v.note_id = old.id
      and v.created_at > now() - interval '10 minutes'
  ) then
    return null;
  end if;

  -- Already saved (e.g. by the app just before it converted the note): an
  -- identical version from the last day adds nothing.
  if exists (
    select 1 from public.note_versions v
    where v.note_id = old.id
      and v.title = old.title
      and v.content = old.content
      and v.format = old.format
      and v.created_at > now() - interval '1 day'
  ) then
    return null;
  end if;

  insert into public.note_versions
    (note_id, user_id, title, content, format, kind, edited_at)
  values (
    old.id,
    old.user_id,
    old.title,
    old.content,
    old.format,
    case when converting then 'conversion' else 'auto' end,
    coalesce(old.client_modified_at, old.updated_at)
  );
  return null;
end;
$$;

drop trigger if exists snapshot_note_version on public.notes;
create trigger snapshot_note_version
  after update of title, content, format on public.notes
  for each row
  when (old.title is distinct from new.title
        or old.content is distinct from new.content
        or old.format is distinct from new.format)
  execute function public.snapshot_note_version();

create or replace function public.prune_note_versions()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  -- Thin by age tier: keep the newest version in each bucket. Versions from
  -- the last 24 hours, and versions from before a format conversion, are
  -- each their own bucket, so all of them are kept.
  delete from public.note_versions v
  where v.note_id = new.note_id
    and v.id not in (
      select distinct on (bucket) id
      from (
        select
          id,
          edited_at,
          case
            when kind = 'conversion'
              then 'conversion:' || id::text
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

  -- Safety cap: at most 100 versions per note, of every kind.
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
