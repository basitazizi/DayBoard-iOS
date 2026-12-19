-- DayBoard: abuse limits and hardening (security audit M2, L1, L2).
--
-- 1. Text / list size limits on every user-written column, far above real use
--    (longest title today ~200 characters, longest note ~450).
-- 2. A cap on rows per account per table, so one account can't fill the database.
-- 3. Items can only link to the same person's tasks, classes, habits and sessions.
-- 4. Function search paths pinned; leftover signed-out (anon) grants removed.
--
-- Limits apply to every writer: web, iOS, Android and the Canvas sync.

-- ---------------------------------------------------------------------------
-- 1. Size limits
-- ---------------------------------------------------------------------------

alter table public.tasks
  add constraint tasks_title_len check (char_length(title) <= 500),
  add constraint tasks_description_len check (description is null or char_length(description) <= 20000),
  add constraint tasks_small_text_len check (
    coalesce(char_length(priority), 0) <= 100 and coalesce(char_length(status), 0) <= 100
    and coalesce(char_length(category), 0) <= 100 and coalesce(char_length(created_by), 0) <= 100),
  add constraint tasks_steps_size check (steps is null or pg_column_size(steps) <= 100000);

alter table public.assignments
  add constraint assignments_title_len check (char_length(title) <= 500),
  add constraint assignments_text_len check (
    coalesce(char_length(description), 0) <= 20000 and coalesce(char_length(notes), 0) <= 20000),
  add constraint assignments_small_text_len check (
    coalesce(char_length(assignment_type), 0) <= 100 and coalesce(char_length(status), 0) <= 100
    and coalesce(char_length(source), 0) <= 100 and coalesce(char_length(external_id), 0) <= 500
    and coalesce(char_length(external_url), 0) <= 2000 and coalesce(char_length(source_hash), 0) <= 200),
  add constraint assignments_edited_fields_len check (coalesce(cardinality(edited_fields), 0) <= 50),
  add constraint assignments_steps_size check (steps is null or pg_column_size(steps) <= 100000);

alter table public.events
  add constraint events_title_len check (char_length(title) <= 500),
  add constraint events_description_len check (description is null or char_length(description) <= 20000),
  add constraint events_small_text_len check (
    coalesce(char_length(category), 0) <= 100 and coalesce(char_length(location), 0) <= 500
    and coalesce(char_length(repeat_type), 0) <= 100 and coalesce(char_length(priority), 0) <= 100
    and coalesce(char_length(status), 0) <= 100 and coalesce(char_length(source), 0) <= 100
    and coalesce(char_length(external_id), 0) <= 500 and coalesce(char_length(external_url), 0) <= 2000
    and coalesce(char_length(source_hash), 0) <= 200),
  add constraint events_arrays_len check (
    coalesce(cardinality(repeat_days), 0) <= 31 and coalesce(cardinality(edited_fields), 0) <= 50);

alter table public.exams
  add constraint exams_title_len check (char_length(title) <= 500),
  add constraint exams_notes_len check (notes is null or char_length(notes) <= 20000),
  add constraint exams_small_text_len check (
    coalesce(char_length(source), 0) <= 100 and coalesce(char_length(external_id), 0) <= 500
    and coalesce(char_length(external_url), 0) <= 2000 and coalesce(char_length(source_hash), 0) <= 200),
  add constraint exams_edited_fields_len check (coalesce(cardinality(edited_fields), 0) <= 50);

alter table public.courses
  add constraint courses_text_len check (
    coalesce(char_length(code), 0) <= 50 and coalesce(char_length(name), 0) <= 200
    and coalesce(char_length(professor), 0) <= 200 and coalesce(char_length(days), 0) <= 100
    and coalesce(char_length(room), 0) <= 200 and coalesce(char_length(semester), 0) <= 100
    and coalesce(char_length(website), 0) <= 2000);

alter table public.notes
  add constraint notes_title_len check (title is null or char_length(title) <= 500),
  add constraint notes_content_len check (content is null or char_length(content) <= 50000),
  add constraint notes_category_len check (category is null or char_length(category) <= 100);

alter table public.habits
  add constraint habits_text_len check (
    char_length(name) <= 200 and coalesce(char_length(icon), 0) <= 50
    and coalesce(char_length(schedule_type), 0) <= 100),
  add constraint habits_target_days_len check (coalesce(cardinality(target_days), 0) <= 31);

alter table public.focus_sessions
  add constraint focus_sessions_text_len check (
    coalesce(char_length(focus_reason), 0) <= 500 and coalesce(char_length(music), 0) <= 100
    and coalesce(char_length(music_url), 0) <= 2000);

alter table public.task_sessions
  add constraint task_sessions_type_len check (type is null or char_length(type) <= 100);

alter table public.profiles
  add constraint profiles_text_len check (
    coalesce(char_length(display_name), 0) <= 200 and coalesce(char_length(timezone), 0) <= 64
    and coalesce(char_length(avatar_url), 0) <= 2000);

alter table public.settings
  add constraint settings_text_len check (
    coalesce(char_length(timezone), 0) <= 64 and coalesce(char_length(week_start_day), 0) <= 20);

alter table public.canvas_connections
  add constraint canvas_connections_json_size check (
    pg_column_size(settings) <= 100000 and pg_column_size(course_map) <= 100000);

-- ---------------------------------------------------------------------------
-- 2. Rows per account
-- ---------------------------------------------------------------------------

-- Indexes so each count is quick (also fixes the "unindexed foreign key" advisor notes).
create index if not exists tasks_user_id_idx on public.tasks (user_id);
create index if not exists habits_user_id_idx on public.habits (user_id);
create index if not exists habit_logs_user_id_idx on public.habit_logs (user_id);
create index if not exists notes_user_id_idx on public.notes (user_id);
create index if not exists task_sessions_user_id_idx on public.task_sessions (user_id);
create index if not exists assignments_user_id_idx on public.assignments (user_id);
create index if not exists events_user_id_idx on public.events (user_id);
create index if not exists exams_user_id_idx on public.exams (user_id);
create index if not exists courses_user_id_idx on public.courses (user_id);
create index if not exists focus_sessions_user_id_idx on public.focus_sessions (user_id);

-- TG_ARGV[0] = the most rows one account may have in this table.
create or replace function public.enforce_row_limit()
returns trigger
language plpgsql
security invoker
set search_path = ''
as $$
declare
  max_rows integer := TG_ARGV[0]::integer;
  existing integer;
begin
  execute format('select count(*) from public.%I where user_id = $1', TG_TABLE_NAME)
    into existing using new.user_id;
  if existing >= max_rows then
    raise exception 'DayBoard limit reached: an account can have at most % rows in %.', max_rows, TG_TABLE_NAME
      using errcode = 'check_violation';
  end if;
  return new;
end;
$$;

revoke all on function public.enforce_row_limit() from public, anon, authenticated;

create trigger tasks_row_limit before insert on public.tasks for each row execute function public.enforce_row_limit('5000');
create trigger assignments_row_limit before insert on public.assignments for each row execute function public.enforce_row_limit('5000');
create trigger events_row_limit before insert on public.events for each row execute function public.enforce_row_limit('5000');
create trigger exams_row_limit before insert on public.exams for each row execute function public.enforce_row_limit('2000');
create trigger courses_row_limit before insert on public.courses for each row execute function public.enforce_row_limit('200');
create trigger notes_row_limit before insert on public.notes for each row execute function public.enforce_row_limit('2000');
create trigger habits_row_limit before insert on public.habits for each row execute function public.enforce_row_limit('200');
create trigger habit_logs_row_limit before insert on public.habit_logs for each row execute function public.enforce_row_limit('50000');
create trigger focus_sessions_row_limit before insert on public.focus_sessions for each row execute function public.enforce_row_limit('20000');
create trigger task_sessions_row_limit before insert on public.task_sessions for each row execute function public.enforce_row_limit('20000');

-- ---------------------------------------------------------------------------
-- 3. Links must point at the same person's items
-- ---------------------------------------------------------------------------

-- True when `item` exists in one of `tables` but belongs to someone other than `owner`.
-- Missing items are allowed (some links are kept after the item is deleted).
create or replace function public.owned_by_someone_else(item uuid, owner uuid, tables text[])
returns boolean
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  t text;
  found boolean;
begin
  if item is null then
    return false;
  end if;
  foreach t in array tables loop
    execute format('select exists (select 1 from public.%I where id = $1 and user_id is distinct from $2)', t)
      into found using item, owner;
    if found then
      return true;
    end if;
  end loop;
  return false;
end;
$$;

revoke all on function public.owned_by_someone_else(uuid, uuid, text[]) from public, anon, authenticated;

create or replace function public.enforce_own_links()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if TG_TABLE_NAME = 'tasks' then
    if public.owned_by_someone_else(new.course_id, new.user_id, array['courses'])
      or public.owned_by_someone_else(new.assignment_id, new.user_id, array['assignments'])
      or public.owned_by_someone_else(new.event_id, new.user_id, array['events']) then
      raise exception 'You can only link your own items.' using errcode = 'insufficient_privilege';
    end if;
  elsif TG_TABLE_NAME = 'events' then
    if public.owned_by_someone_else(new.linked_course_id, new.user_id, array['courses'])
      or public.owned_by_someone_else(new.linked_task_id, new.user_id, array['tasks', 'assignments']) then
      raise exception 'You can only link your own items.' using errcode = 'insufficient_privilege';
    end if;
  elsif TG_TABLE_NAME = 'exams' then
    if public.owned_by_someone_else(new.course_id, new.user_id, array['courses']) then
      raise exception 'You can only link your own items.' using errcode = 'insufficient_privilege';
    end if;
  elsif TG_TABLE_NAME = 'focus_sessions' then
    if public.owned_by_someone_else(new.task_id, new.user_id, array['tasks']) then
      raise exception 'You can only link your own items.' using errcode = 'insufficient_privilege';
    end if;
  elsif TG_TABLE_NAME = 'task_sessions' then
    if public.owned_by_someone_else(new.task_id, new.user_id, array['tasks'])
      or public.owned_by_someone_else(new.focus_session_id, new.user_id, array['focus_sessions']) then
      raise exception 'You can only link your own items.' using errcode = 'insufficient_privilege';
    end if;
  elsif TG_TABLE_NAME = 'habit_logs' then
    if public.owned_by_someone_else(new.habit_id, new.user_id, array['habits']) then
      raise exception 'You can only link your own items.' using errcode = 'insufficient_privilege';
    end if;
  end if;
  return new;
end;
$$;

revoke all on function public.enforce_own_links() from public, anon, authenticated;

create trigger tasks_own_links before insert or update on public.tasks for each row execute function public.enforce_own_links();
create trigger events_own_links before insert or update on public.events for each row execute function public.enforce_own_links();
create trigger exams_own_links before insert or update on public.exams for each row execute function public.enforce_own_links();
create trigger focus_sessions_own_links before insert or update on public.focus_sessions for each row execute function public.enforce_own_links();
create trigger task_sessions_own_links before insert or update on public.task_sessions for each row execute function public.enforce_own_links();
create trigger habit_logs_own_links before insert or update on public.habit_logs for each row execute function public.enforce_own_links();

-- ---------------------------------------------------------------------------
-- 4. Hardening
-- ---------------------------------------------------------------------------

alter function public.set_updated_at() set search_path = '';
alter function public.delete_my_account() set search_path = '';

-- Signed-out visitors never read or write these (RLS already blocks them); remove the grants too.
revoke all on public.profiles from anon;
revoke all on public.settings from anon;
