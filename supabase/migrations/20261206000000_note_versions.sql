-- Note history ("versions").
--
-- note_versions holds earlier title/content states of a note so the user can
-- browse and restore them. It is SERVER-ONLY: the app fetches it on demand
-- when the history view is opened (online only) and never syncs it into
-- local SQLite, so it is deliberately absent from the realtime publication.
--
-- Snapshots are taken by an AFTER UPDATE trigger on notes: when the title or
-- content changes, the OLD state is saved — but at most once per 10 minutes
-- per note, so a long editing session yields one version per ~10 minutes
-- rather than one per autosave. The app also inserts a snapshot of the
-- current text itself just before a restore, so a restore never loses work.
-- Versions older than 90 days are pruned whenever a note gets a new one.
--
--   edited_at   when that text was last edited (the note's client clock),
--               shown to the user as the version's date.
--   created_at  when the snapshot was taken (server clock); drives the
--               10-minute throttle and the 90-day pruning.
--
-- Additive and independent of the client release: older clients simply
-- don't show history.

create table if not exists public.note_versions (
  id uuid primary key default gen_random_uuid(),
  note_id uuid not null references public.notes(id) on delete cascade,
  user_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
  title text not null default '',
  content text not null default '',
  edited_at timestamptz not null default now(),
  created_at timestamptz not null default now()
);

create index if not exists note_versions_note_created_idx
  on public.note_versions(note_id, created_at desc);

alter table public.note_versions enable row level security;

drop policy if exists "Users access own note versions" on public.note_versions;
create policy "Users access own note versions" on public.note_versions
  for all using (auth.uid() = user_id) with check (auth.uid() = user_id);

grant select, insert, delete on public.note_versions to authenticated;

-- Runs as the updating user (SECURITY INVOKER), so the RLS policy above
-- applies to its reads and writes: it can only see and write that user's
-- own versions, and old.user_id is that user.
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

  delete from public.note_versions
  where note_id = old.id
    and created_at < now() - interval '90 days';

  return null;
end;
$$;

drop trigger if exists snapshot_note_version on public.notes;
create trigger snapshot_note_version
  after update of title, content on public.notes
  for each row
  when (old.title is distinct from new.title
        or old.content is distinct from new.content)
  execute function public.snapshot_note_version();
