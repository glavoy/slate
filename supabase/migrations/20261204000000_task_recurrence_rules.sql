-- Richer task recurrence: every weekday, every two weeks, monthly-by-weekday
-- ("the 2nd & 4th Tuesday"), and series end conditions.
--
--   recurrence_rule   JSON text, only for 'monthly_weekday':
--                     {"weekday": 2, "ordinals": [2, 4]}
--                     weekday 1 = Monday .. 7 = Sunday; ordinal -1 = last.
--   recurrence_until  last allowed occurrence date; null = no end date.
--   recurrence_count  total occurrences in the series; null = no limit.
--   occurrence_index  1-based position of this row within its series.
--
-- Additive. Apply BEFORE shipping the client release that sends these columns.
-- Older clients must be updated before any task uses the new enum values: they
-- cannot parse them.

alter type public.recurrence_type add value if not exists 'weekdays';
alter type public.recurrence_type add value if not exists 'biweekly';
alter type public.recurrence_type add value if not exists 'monthly_weekday';

alter table public.tasks
  add column if not exists recurrence_rule text,
  add column if not exists recurrence_until date,
  add column if not exists recurrence_count integer,
  add column if not exists occurrence_index integer not null default 1;
