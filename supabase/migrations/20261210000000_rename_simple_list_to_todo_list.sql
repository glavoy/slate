-- The To Do section's table kept the name `simple_list` from when the section
-- was called "Simple List". Rename it. A rename keeps the rows, the
-- set_updated_at / bump_version triggers, RLS and its policy, and the
-- supabase_realtime publication membership; `version` values are untouched,
-- so every device's compare-and-swap baseline stays valid.
alter table public.simple_list rename to todo_list;

alter index if exists public.simple_list_user_updated_idx
  rename to todo_list_user_updated_idx;

do $$
begin
  if exists (
    select 1 from pg_constraint
    where conrelid = 'public.todo_list'::regclass and conname = 'simple_list_pkey'
  ) then
    alter table public.todo_list rename constraint simple_list_pkey to todo_list_pkey;
  end if;
  if exists (
    select 1 from pg_constraint
    where conrelid = 'public.todo_list'::regclass
      and conname = 'simple_list_user_id_fkey'
  ) then
    alter table public.todo_list
      rename constraint simple_list_user_id_fkey to todo_list_user_id_fkey;
  end if;
  if exists (
    select 1 from pg_policies
    where schemaname = 'public' and tablename = 'todo_list'
      and policyname = 'Users access own simple list'
  ) then
    alter policy "Users access own simple list" on public.todo_list
      rename to "Users access own to do list";
  end if;
end;
$$;
