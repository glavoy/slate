# Slate

A personal productivity app for macOS, Windows, and Android — tasks, notes, a to-do list, and a metrics tracker — built with Flutter and Supabase, local-first with offline support.

## Build for macOS

Requires Flutter with Dart 3.13 or later, Xcode, and macOS 12 or later.
Create the local-only `lib/env/env.dart` configuration with `Env.supabaseUrl`
and `Env.supabaseAnonKey`, then run:

```sh
flutter pub get
dart run build_runner build
flutter build macos --release
```

Generated model and provider files are ignored by Git. Regenerate them after
cloning the repository or updating code generation dependencies. The release
app is written to `build/macos/Build/Products/Release/slate.app`.

## Features

### Tasks
- Title, due date, due time, and notes.
- **List view** groups active items into Overdue and Upcoming, with a separate Completed footer (undo or permanently delete).
- **Calendar view** (toggle in-page) shows a weekly or monthly grid; pick a day to see and manage that day's tasks.
- **Recurring tasks** — daily, every weekday, weekly, every 2 weeks, monthly, yearly, or a custom monthly-by-weekday rule (e.g. the 2nd & 4th Tuesday, the last Friday). A series can repeat forever, until a date, or for a set number of occurrences. Completing one occurrence schedules the next; future occurrences are projected on the calendar.
- New tasks default their due time to the next full hour.
- **Search** (search icon or ⌘/Ctrl+F) across open and completed tasks by title and notes.
- Right-click (desktop) opens an edit/delete menu; tap (mobile) opens the task, swipe to delete. Edit or delete a single occurrence or all remaining in a series.
- **In-app due task alerts** — a banner appears when a task comes due; snooze or dismiss it. All-day tasks (no due time) alert at a configurable hour. There are no OS-level push notifications.

### Notes
- Rich-text title + body editor (bold, italics, lists, links, etc.). Typed URLs become links automatically; ⌘/Ctrl+click (desktop) or long-press (mobile) opens one in the browser.
- **Markdown notes** — convert any note to Markdown (or back to rich text) from the editor's ⋮ menu. A Markdown note has a Write / Preview switch: Write edits the raw Markdown, Preview renders headings, emphasis, lists, task lists, links, quotes, code blocks and tables. Each note reopens in the view you last used on that device. Converting saves the note's previous version in history first (even offline), and things the other format can't show — tables, images, HTML when converting to rich text — stay as readable Markdown text.
- Compact title-only list, sorted by most recently edited, with search across title, body and tags.
- **Tags** — add tags under a note's title (with suggestions from tags you already use). Each tag gets its own colour; tap a tag above the list to show only those notes.
- On desktop the notes list can be hidden (sidebar button or ⌘/Ctrl+\\) for a wider editor.
- Debounced auto-save while you type.
- **History** — browse earlier versions of a note on a slider and restore one (the text it replaces is kept too). A version is saved at most every 10 minutes while you edit. The version from just before a format conversion is always kept. Older history is thinned (every version from the last day, then one per day for a month, one per week for a year, one per month after that, up to 100 per note), so rarely edited notes keep years of history. Viewing history needs a connection.
- Soft-delete with a Trash view to restore or permanently delete.

### To Do
- A single running rich-text checklist, separate from Tasks — a scratchpad-style list for quick items rather than dated tasks.

### Tracker
- Three kinds of metric, chosen when it is created:
  - **Number** — one value per entry (water, steps, weight). Each metric either **sums** its entries (totals per day) or **averages** them (gaps on days with no entry rather than zero).
  - **Yes/No** — a daily habit: tap the circle on its tile to mark today done. Stats show days done this week and month, and the current streak.
  - **Multiple numbers** — several named values per entry, e.g. blood pressure (systolic / diastolic / pulse). Charts draw one line per field; stats show the latest reading and 7- and 30-day averages.
- Presets for Blood pressure, Weight and a daily habit fill in the new-metric form. Name, unit, field names and Sum/Average can be edited later; the kind cannot.
- Log values with a date (and optional time and note), view per-kind stats on each tile, and a scrollable bar/line chart by day, week, month or year. Export a metric's entries as CSV.
- Can be hidden from the navigation in Settings if unused.

### Settings
- Light / dark mode.
- Configurable date format (e.g. `Mon Jan 5`, `Jan 5, 2026`, `5 Jan 2026`, `5/1/2026`, `1/5/2026`, `2026-01-05`), applied throughout the app and time format (12-hour / 24-hour).
- Show/hide completed tasks and the Tracker section; enable/disable due task alerts and set the all-day alert time.
- **Export all data** — saves a `.zip` (save dialog on macOS, share sheet elsewhere) holding a full JSON backup (`slate-backup.json`), `tasks.csv`, `todo.csv` and one `tracker/<metric>.csv` per metric for Excel/Numbers, and every note as Markdown under `notes/` (trashed notes in `notes/Trash/`). It is built from the local database, so it works offline.
- Account info and sign-out.

### Across the app
- **Email + password authentication** with per-user data isolation (Postgres RLS on every table).
- **Local-first with sync** — all reads and writes go through a local SQLite database first, so the app is fully usable offline; changes sync to Supabase in the background, with Realtime used as an acceleration path while the app is in the foreground. Conflicting edits are reconciled by last-modified time, and conflicting note edits are preserved as a "conflicted copy" rather than silently dropped.
- **Adaptive navigation** — `NavigationRail` on desktop (macOS/Windows/Linux), `NavigationBar` on mobile, across Tasks, Notes, Tracker, and To Do.

## Tech Stack

| Layer               | Technology                              |
| ------------------- | ---------------------------------------- |
| Framework           | Flutter (macOS, Windows, Android)        |
| Local database      | SQLite (local-first reads/writes)        |
| Backend / database  | Supabase (PostgreSQL with RLS)           |
| Authentication      | Supabase Auth (email + password)         |
| Sync                | Custom bidirectional push/pull, with Supabase Realtime as a foreground acceleration path |
| State management    | Riverpod (with code generation)          |
| Data models         | freezed + json_serializable              |
| Local preferences   | shared_preferences                       |
| Rich text editing   | flutter_quill                            |
| Calendar UI         | table_calendar                           |

## Architecture

The app follows a local-first, thin-layer pattern, repeated for every section:

```
freezed model  →  Repository (local SQLite CRUD + sync scheduling)  →  @riverpod Notifier  →  Screen / Widget
```

Repositories write to SQLite first and mark rows pending sync; a sync service then pushes and pulls changes with Supabase in the background. Providers listen for sync updates and refresh automatically, so every screen reflects both local edits and remote changes without a refresh button — and the app
keeps working when offline.

Authentication is enforced at the database — every table has `user_id uuid default auth.uid()` and a `for all` RLS policy. App code never sets `user_id` on insert; Postgres fills it from the JWT.
