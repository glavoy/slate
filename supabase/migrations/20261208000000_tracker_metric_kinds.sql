-- Tracker metric kinds.
--
-- tracker_metrics gains:
--   kind         'number'  one value per entry (the only kind until now)
--                'yes_no'  a habit: an entry means "done" on that date
--                'multi'   several numbers per entry, e.g. blood pressure
--   field_names  JSON text array naming a multi metric's numbers, e.g.
--                ["Systolic","Diastolic","Pulse"]; '[]' for other kinds
--   aggregation  how entries combine within a day, week or month on charts
--                and stats: 'sum' (water, steps) or 'average' (weight).
--                Multi metrics always average.
--
-- tracker_entries gains:
--   extra_values JSON text array with a multi entry's 2nd and later numbers
--                (null where left blank). The first number stays in value,
--                so CSV exports and older app versions keep working.
--
-- Additive and backward compatible: existing metrics become number + sum,
-- exactly how they behaved before. Older clients ignore the new columns and
-- never send them, so they cannot clear them.

alter table public.tracker_metrics
  add column if not exists kind text not null default 'number',
  add column if not exists field_names text not null default '[]',
  add column if not exists aggregation text not null default 'sum';

alter table public.tracker_metrics
  drop constraint if exists tracker_metrics_kind_check;
alter table public.tracker_metrics
  add constraint tracker_metrics_kind_check
  check (kind in ('number', 'yes_no', 'multi'));

alter table public.tracker_metrics
  drop constraint if exists tracker_metrics_aggregation_check;
alter table public.tracker_metrics
  add constraint tracker_metrics_aggregation_check
  check (aggregation in ('sum', 'average'));

alter table public.tracker_entries
  add column if not exists extra_values text not null default '[]';
