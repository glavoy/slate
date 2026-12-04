-- Grant the synced tables to signed-in users explicitly instead of relying on
-- Supabase's default privileges. The hosted project already has these grants,
-- so this changes nothing there, but a fresh local stack does not add them,
-- which left every synced table unreadable through the API. RLS still limits
-- each user to their own rows.
grant select, insert, update, delete on
  public.tasks,
  public.notes,
  public.todo_list,
  public.tracker_metrics,
  public.tracker_entries
to authenticated;
