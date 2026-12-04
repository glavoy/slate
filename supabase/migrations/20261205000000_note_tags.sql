-- Note tags.
--
--   tags  JSON text array of tag names, e.g. '["work","ideas"]'.
--         Stored as JSON text (like tasks.recurrence_rule) so the client's
--         local-first sync engine round-trips it unchanged. Colours are
--         derived client-side from the tag name, so nothing else is stored.
--
-- Additive, with a default. Apply BEFORE shipping the client release that
-- sends this column (pushes from that client fail until it exists). Older
-- clients never send it, so they leave existing tags untouched.

alter table public.notes
  add column if not exists tags text not null default '[]';
