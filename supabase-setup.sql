-- Catling Advocacy family portal: database setup (already applied to the test project).
-- Keep this file so the same setup can be rebuilt in a new Supabase project.
create schema if not exists private;
revoke all on schema private from public, anon;
grant usage on schema private to authenticated;

create table public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  role text not null default 'parent' check (role in ('parent','admin')),
  full_name text, email text, created_at timestamptz not null default now());
alter table public.profiles enable row level security;

create or replace function private.is_admin() returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.profiles p where p.id = (select auth.uid()) and p.role = 'admin'); $$;
revoke all on function private.is_admin() from public, anon;
grant execute on function private.is_admin() to authenticated;

create or replace function private.handle_new_user() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  insert into public.profiles (id, role, full_name, email)
  values (new.id, 'parent', left(coalesce(new.raw_user_meta_data->>'full_name',''), 200), new.email);
  return new; end; $$;
revoke all on function private.handle_new_user() from public, anon, authenticated;
create trigger on_auth_user_created after insert on auth.users
  for each row execute function private.handle_new_user();

create policy "own profile or admin can read" on public.profiles for select to authenticated
  using (id = (select auth.uid()) or (select private.is_admin()));

create table public.intake_forms (
  id uuid primary key default gen_random_uuid(),
  user_id uuid default auth.uid() references auth.users(id) on delete cascade,
  name text check (char_length(name) <= 200), email text check (char_length(email) <= 200),
  phone text check (char_length(phone) <= 50), state text check (char_length(state) <= 50),
  child text check (char_length(child) <= 200),
  child_age text check (child_age is null or char_length(child_age) <= 30),
  child_grade text check (child_grade is null or char_length(child_grade) <= 60),
  plan text check (char_length(plan) <= 300),
  docs text check (char_length(docs) <= 500), story text check (char_length(story) <= 5000),
  contact text check (char_length(contact) <= 100), created_at timestamptz not null default now());
create index intake_forms_user_id_idx on public.intake_forms (user_id);
alter table public.intake_forms enable row level security;
create policy "intake select own or admin" on public.intake_forms for select to authenticated
  using (user_id = (select auth.uid()) or (select private.is_admin()));
create policy "intake insert own" on public.intake_forms for insert to authenticated
  with check (user_id = (select auth.uid()));

-- Every intake question must be answered (checked for new rows only).
alter table public.intake_forms add constraint intake_all_answers_required check (
  char_length(btrim(coalesce(name,''))) > 0 and char_length(btrim(coalesce(phone,''))) > 0
  and char_length(btrim(coalesce(state,''))) > 0 and char_length(btrim(coalesce(child,''))) > 0
  and char_length(btrim(coalesce(plan,''))) > 0 and char_length(btrim(coalesce(docs,''))) > 0
  and char_length(btrim(coalesce(story,''))) > 0 and char_length(btrim(coalesce(contact,''))) > 0
  and coalesce(email,'') ~* '^\S+@\S+\.\S+$') not valid;

alter table public.intake_forms add constraint intake_child_age_grade_required check (
  char_length(btrim(coalesce(child_age,''))) > 0 and char_length(btrim(coalesce(child_grade,''))) > 0) not valid;

create policy "intake insert before account" on public.intake_forms for insert to anon
  with check (user_id is null);

-- When someone confirms an account, join any earlier intake that used the same email.
create or replace function private.claim_intakes() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.email_confirmed_at is not null and (tg_op = 'INSERT' or old.email_confirmed_at is null) then
    update public.intake_forms set user_id = new.id
    where user_id is null and email is not null and lower(email) = lower(new.email);
  end if;
  return new; end; $$;
revoke all on function private.claim_intakes() from public, anon, authenticated;
create trigger on_auth_user_confirmed after insert or update of email_confirmed_at on auth.users
  for each row execute function private.claim_intakes();

create table public.meeting_requests (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
  m_name text check (char_length(m_name) <= 200), m_email text check (char_length(m_email) <= 200),
  m_phone text check (char_length(m_phone) <= 50), m_type text check (char_length(m_type) <= 200),
  m_date text check (char_length(m_date) <= 100), m_days text check (char_length(m_days) <= 200),
  m_method text check (m_method is null or m_method in ('Phone call','Video chat')),
  m_child text check (m_child is null or char_length(m_child) <= 200),
  m_notes text check (char_length(m_notes) <= 3000), created_at timestamptz not null default now());
create index meeting_requests_user_id_idx on public.meeting_requests (user_id);
alter table public.meeting_requests enable row level security;
create policy "meetings select own or admin" on public.meeting_requests for select to authenticated
  using (user_id = (select auth.uid()) or (select private.is_admin()));
create policy "meetings insert own" on public.meeting_requests for insert to authenticated
  with check (user_id = (select auth.uid()));

create table public.family_files (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  file_name text not null check (char_length(file_name) <= 255),
  storage_path text not null unique, note text check (char_length(note) <= 500),
  child text check (child is null or char_length(child) <= 200),
  uploaded_by uuid not null default auth.uid() references auth.users(id) on delete cascade,
  created_at timestamptz not null default now());
create index family_files_user_id_idx on public.family_files (user_id);
create index family_files_uploaded_by_idx on public.family_files (uploaded_by);
alter table public.family_files enable row level security;
create policy "files select own or admin" on public.family_files for select to authenticated
  using (user_id = (select auth.uid()) or (select private.is_admin()));
create policy "files insert own or admin" on public.family_files for insert to authenticated
  with check ((user_id = (select auth.uid()) and uploaded_by = (select auth.uid()))
    or ((select private.is_admin()) and uploaded_by = (select auth.uid())));
create policy "files delete admin or own upload" on public.family_files for delete to authenticated
  using ((select private.is_admin()) or (user_id = (select auth.uid()) and uploaded_by = (select auth.uid())));

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('family-files','family-files', false, 10485760,
  array['application/pdf','image/png','image/jpeg','image/heic','application/msword',
  'application/vnd.openxmlformats-officedocument.wordprocessingml.document','text/plain'])
on conflict (id) do nothing;
create policy "storage read own folder or admin" on storage.objects for select to authenticated
  using (bucket_id = 'family-files' and ((storage.foldername(name))[1] = (select auth.uid())::text or (select private.is_admin())));
create policy "storage upload own folder or admin" on storage.objects for insert to authenticated
  with check (bucket_id = 'family-files' and ((storage.foldername(name))[1] = (select auth.uid())::text or (select private.is_admin())));
create policy "storage delete admin or own" on storage.objects for delete to authenticated
  using (bucket_id = 'family-files' and ((select private.is_admin())
    or ((storage.foldername(name))[1] = (select auth.uid())::text and owner_id = (select auth.uid())::text)));

-- Intake answers have no delete policy on purpose: nobody can delete them from the site.
create policy "meetings delete own or admin" on public.meeting_requests for delete to authenticated
  using (user_id = (select auth.uid()) or (select private.is_admin()));

-- Make Amy an admin AFTER she has created her account on the site:
-- update public.profiles set role = 'admin' where email = 'amy@example.com';


-- =====================================================================
-- Account approval (run after everything above). New sign-ups start as
-- "pending". Only an admin can approve or deny. Pending and denied people
-- cannot read or write any family data. Triggers queue the emails.
-- =====================================================================
alter table public.profiles
  add column if not exists status text not null default 'approved' check (status in ('pending','approved','denied')),
  add column if not exists deny_reason text check (deny_reason is null or char_length(deny_reason) <= 1000),
  add column if not exists decided_at timestamptz,
  add column if not exists decided_by uuid references auth.users(id) on delete set null;
alter table public.profiles alter column status set default 'pending';
alter table public.profiles add constraint denied_needs_reason check (
  status <> 'denied' or char_length(btrim(coalesce(deny_reason,''))) > 0);

create or replace function private.is_approved() returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.profiles p
    where p.id = (select auth.uid()) and (p.status = 'approved' or p.role = 'admin'));
$$;
grant execute on function private.is_approved() to authenticated;

create table public.app_settings (key text primary key, value text not null);
alter table public.app_settings enable row level security;
revoke all on table public.app_settings from anon, authenticated;
-- Change this to the real site address (see README), for example https://amy.github.io/portal/
insert into public.app_settings (key, value) values ('site_url', 'https://YOUR-SITE-ADDRESS/');

create table public.email_outbox (
  id uuid primary key default gen_random_uuid(),
  to_email text not null check (char_length(to_email) <= 300),
  subject text not null check (char_length(subject) <= 300),
  body text not null check (char_length(body) <= 5000),
  kind text,
  status text not null default 'queued' check (status in ('queued','sent','failed')),
  error text,
  created_at timestamptz not null default now(),
  sent_at timestamptz);
alter table public.email_outbox enable row level security;
revoke all on table public.email_outbox from anon, authenticated;
grant select on table public.email_outbox to authenticated;
create policy "outbox select admin" on public.email_outbox for select to authenticated
  using ((select private.is_admin()));

create or replace function private.notify_new_request() returns trigger
language plpgsql security definer set search_path = '' as $$
declare site text;
begin
  if new.status = 'pending' and new.role = 'parent' then
    select value into site from public.app_settings where key = 'site_url';
    insert into public.email_outbox (to_email, subject, body, kind)
    select a.email, 'New intake and account request from ' || coalesce(nullif(new.full_name,''), new.email),
      coalesce(nullif(new.full_name,''), '(no name)') || ' (' || coalesce(new.email,'') || ') sent an intake and asked for a family portal account.' || E'\n\n' ||
      'Open the Admin page to read the intake and approve or deny it: ' || coalesce(site,'') || '#admin',
      'request'
    from public.profiles a where a.role = 'admin' and a.email is not null;
  end if;
  return new;
end $$;
create trigger on_profile_request after insert on public.profiles
  for each row execute function private.notify_new_request();

create or replace function private.stamp_decision() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.status is distinct from old.status then
    new.decided_at := now();
    new.decided_by := (select auth.uid());
    if new.status = 'approved' then new.deny_reason := null; end if;
  end if;
  return new;
end $$;
create trigger profile_stamp_decision before update on public.profiles
  for each row execute function private.stamp_decision();

create or replace function private.notify_decision() returns trigger
language plpgsql security definer set search_path = '' as $$
declare site text;
begin
  if old.status = 'pending' and new.status in ('approved','denied') and new.email is not null then
    select value into site from public.app_settings where key = 'site_url';
    if new.status = 'approved' then
      insert into public.email_outbox (to_email, subject, body, kind) values (new.email,
        'Your intake and family portal account were accepted',
        'Hello ' || coalesce(nullif(new.full_name,''), 'there') || ',' || E'\n\n' ||
        'Amy accepted your intake and approved your account. You can sign in now: ' || coalesce(site,'') || '#signin', 'approved');
    else
      insert into public.email_outbox (to_email, subject, body, kind) values (new.email,
        'About your intake and account request',
        'Hello ' || coalesce(nullif(new.full_name,''), 'there') || ',' || E'\n\n' ||
        'Amy was not able to accept your intake and account request.' || E'\n\n' ||
        'Her reason: ' || coalesce(new.deny_reason,'') || E'\n\n' ||
        'If you think this is a mistake, please contact Amy directly.', 'denied');
    end if;
  end if;
  return new;
end $$;
create trigger on_profile_decision after update of status on public.profiles
  for each row execute function private.notify_decision();

create policy "admin decides requests" on public.profiles for update to authenticated
  using ((select private.is_admin())) with check ((select private.is_admin()));
revoke insert, update, delete, truncate on table public.profiles from anon, authenticated;
grant update (status, deny_reason) on table public.profiles to authenticated;

-- Tighten the family data rules so only approved people (or admins) get in.
drop policy "intake insert own" on public.intake_forms;
create policy "intake insert own" on public.intake_forms for insert to authenticated
  with check (user_id = (select auth.uid()) and (select private.is_approved()));
drop policy "intake select own or admin" on public.intake_forms;
create policy "intake select own or admin" on public.intake_forms for select to authenticated
  using ((user_id = (select auth.uid()) and (select private.is_approved())) or (select private.is_admin()));
drop policy "meetings insert own" on public.meeting_requests;
create policy "meetings insert own" on public.meeting_requests for insert to authenticated
  with check (user_id = (select auth.uid()) and (select private.is_approved()));
drop policy "meetings select own or admin" on public.meeting_requests;
create policy "meetings select own or admin" on public.meeting_requests for select to authenticated
  using ((user_id = (select auth.uid()) and (select private.is_approved())) or (select private.is_admin()));
drop policy "meetings delete own or admin" on public.meeting_requests;
create policy "meetings delete own or admin" on public.meeting_requests for delete to authenticated
  using ((user_id = (select auth.uid()) and (select private.is_approved())) or (select private.is_admin()));
drop policy "files select own or admin" on public.family_files;
create policy "files select own or admin" on public.family_files for select to authenticated
  using ((user_id = (select auth.uid()) and (select private.is_approved())) or (select private.is_admin()));
drop policy "files insert own or admin" on public.family_files;
create policy "files insert own or admin" on public.family_files for insert to authenticated
  with check ((user_id = (select auth.uid()) and uploaded_by = (select auth.uid()) and (select private.is_approved()))
    or ((select private.is_admin()) and uploaded_by = (select auth.uid())));
drop policy "files delete admin or own upload" on public.family_files;
create policy "files delete admin or own upload" on public.family_files for delete to authenticated
  using ((select private.is_admin())
    or (user_id = (select auth.uid()) and uploaded_by = (select auth.uid()) and (select private.is_approved())));
drop policy "storage read own folder or admin" on storage.objects;
create policy "storage read own folder or admin" on storage.objects for select to authenticated
  using (bucket_id = 'family-files' and (
    ((storage.foldername(name))[1] = (select auth.uid())::text and (select private.is_approved())) or (select private.is_admin())));
drop policy "storage upload own folder or admin" on storage.objects;
create policy "storage upload own folder or admin" on storage.objects for insert to authenticated
  with check (bucket_id = 'family-files' and (
    ((storage.foldername(name))[1] = (select auth.uid())::text and (select private.is_approved())) or (select private.is_admin())));
drop policy "storage delete admin or own" on storage.objects;
create policy "storage delete admin or own" on storage.objects for delete to authenticated
  using (bucket_id = 'family-files' and ((select private.is_admin()) or
    ((storage.foldername(name))[1] = (select auth.uid())::text and owner_id = (select auth.uid())::text and (select private.is_approved()))));


-- =====================================================================
-- Meeting scheduling, calendar link (run after everything above).
-- Amy schedules or declines each meeting request. Scheduling adds it to the
-- portal calendar. Triggers queue the emails to the family.
-- =====================================================================
alter table public.meeting_requests
  add column status text not null default 'pending' check (status in ('pending','scheduled','declined')),
  add column scheduled_start timestamptz,
  add column duration_min integer not null default 30 check (duration_min between 10 and 480),
  add column admin_note text check (admin_note is null or char_length(admin_note) <= 1000),
  add column decided_at timestamptz;
alter table public.meeting_requests add constraint scheduled_needs_time check (status <> 'scheduled' or scheduled_start is not null);
alter table public.meeting_requests add constraint declined_needs_reason check (status <> 'declined' or char_length(btrim(coalesce(admin_note,''))) > 0);
create index meeting_requests_sched_idx on public.meeting_requests (scheduled_start) where status = 'scheduled';

drop policy "meetings insert own" on public.meeting_requests;
create policy "meetings insert own" on public.meeting_requests for insert to authenticated
  with check (user_id = (select auth.uid()) and (select private.is_approved())
    and status = 'pending' and scheduled_start is null and admin_note is null and decided_at is null);
create policy "meetings update admin" on public.meeting_requests for update to authenticated
  using ((select private.is_admin())) with check ((select private.is_admin()));
revoke update on table public.meeting_requests from anon, authenticated;
grant update (status, scheduled_start, duration_min, admin_note, decided_at) on table public.meeting_requests to authenticated;

create or replace function private.stamp_meeting_decision() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.status is distinct from old.status or new.scheduled_start is distinct from old.scheduled_start then
    new.decided_at := now();
  end if;
  return new;
end $$;
create trigger meeting_stamp_decision before update on public.meeting_requests
  for each row execute function private.stamp_meeting_decision();

create or replace function private.notify_meeting_decision() returns trigger
language plpgsql security definer set search_path = '' as $$
declare dest text; nm text; whenx text;
begin
  select coalesce(nullif(new.m_email,''), p.email) into dest from public.profiles p where p.id = new.user_id;
  if dest is null then return new; end if;
  nm := coalesce(nullif(split_part(coalesce(new.m_name,''),' ',1),''), 'there');
  if new.status = 'scheduled' and (old.status <> 'scheduled' or old.scheduled_start is distinct from new.scheduled_start) then
    whenx := to_char(new.scheduled_start at time zone 'America/New_York', 'FMDay, FMMonth FMDD "at" FMHH12:MI AM') || ' Eastern Time';
    insert into public.email_outbox (to_email, subject, body, kind) values (dest,
      case when old.status = 'scheduled' then 'Your meeting with Amy was moved' else 'Your meeting with Amy is scheduled' end,
      'Hello ' || nm || ',' || E'\n\n' ||
      case when old.status = 'scheduled' then 'Amy moved your meeting to a new time.' else 'Amy scheduled your meeting.' end || E'\n\n' ||
      'When: ' || whenx || ' (' || new.duration_min || ' minutes)' || E'\n' ||
      'How: ' || coalesce(new.m_method,'to be confirmed') || E'\n' ||
      case when new.admin_note is not null and btrim(new.admin_note) <> '' then 'Note from Amy: ' || new.admin_note || E'\n' else '' end ||
      E'\n' || 'If this time does not work, reply to this email or contact Amy directly.', 'meeting_scheduled');
  elsif new.status = 'declined' and old.status <> 'declined' then
    insert into public.email_outbox (to_email, subject, body, kind) values (dest,
      case when old.status = 'scheduled' then 'Your meeting with Amy was cancelled' else 'About your meeting request' end,
      'Hello ' || nm || ',' || E'\n\n' ||
      case when old.status = 'scheduled' then 'Amy had to cancel your meeting.' else 'Amy was not able to schedule this meeting request.' end || E'\n\n' ||
      'Her note: ' || coalesce(new.admin_note,'') || E'\n\n' || 'You are welcome to send a new request or contact Amy directly.', 'meeting_declined');
  end if;
  return new;
end $$;
create trigger on_meeting_decision after update of status, scheduled_start on public.meeting_requests
  for each row execute function private.notify_meeting_decision();

-- Secret token for the calendar link (the calendar-feed Edge Function checks it).
insert into public.app_settings (key, value)
  values ('calendar_token', replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', ''))
  on conflict (key) do nothing;
create or replace function public.my_calendar_token() returns text
language plpgsql stable security definer set search_path = '' as $$
begin
  if not (select private.is_admin()) then return null; end if;
  return (select value from public.app_settings where key = 'calendar_token');
end $$;
create or replace function public.rotate_calendar_token() returns text
language plpgsql security definer set search_path = '' as $$
declare t text;
begin
  if not (select private.is_admin()) then return null; end if;
  t := replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '');
  update public.app_settings set value = t where key = 'calendar_token';
  return t;
end $$;
revoke all on function public.my_calendar_token() from public, anon;
revoke all on function public.rotate_calendar_token() from public, anon;
grant execute on function public.my_calendar_token() to authenticated;
grant execute on function public.rotate_calendar_token() to authenticated;


-- ===== Events: town halls, workshops and webinars =====
create or replace function private.my_states() returns text[]
language sql stable security definer set search_path = '' as $$
  select coalesce(array_agg(distinct i.state) filter (where i.state is not null), '{}'::text[])
  from public.intake_forms i where i.user_id = (select auth.uid());
$$;
grant execute on function private.my_states() to authenticated;

create table if not exists public.events (
  id uuid primary key default gen_random_uuid(),
  title text not null check (char_length(btrim(title)) between 1 and 150),
  kind text not null check (kind in ('Town hall','Workshop','Webinar','Other')),
  starts_at timestamptz not null,
  duration_min integer not null default 60 check (duration_min between 15 and 600),
  format text not null check (format in ('In person','Online','Phone')),
  location text not null check (char_length(btrim(location)) between 1 and 300),
  details text not null check (char_length(btrim(details)) between 1 and 3000),
  audience_states text[] not null default '{}'::text[]
    check (audience_states <@ array['Massachusetts','Maine','New Hampshire','Vermont']::text[]),
  recipient_count integer not null default 0,
  created_by uuid default auth.uid() references auth.users(id) on delete set null,
  created_at timestamptz not null default now()
);
create index if not exists events_starts_idx on public.events (starts_at);
alter table public.events enable row level security;
revoke all on table public.events from anon, authenticated;
grant select, insert, delete on table public.events to authenticated;

create policy "events select audience or admin" on public.events for select to authenticated
  using ((select private.is_admin()) or ((select private.is_approved())
    and (cardinality(audience_states) = 0 or audience_states && (select private.my_states()))));
create policy "events insert admin" on public.events for insert to authenticated
  with check ((select private.is_admin()));
create policy "events delete admin" on public.events for delete to authenticated
  using ((select private.is_admin()));

-- Queues one email per approved family in the chosen states (empty = everyone).
create or replace function private.notify_new_event() returns trigger
language plpgsql security definer set search_path = '' as $$
declare site text; n integer; whenx text;
begin
  select value into site from public.app_settings where key = 'site_url';
  whenx := to_char(new.starts_at at time zone 'America/New_York', 'FMDay, FMMonth FMDD "at" FMHH12:MI AM') || ' Eastern Time';
  with r as (
    select distinct p.email, p.full_name from public.profiles p
    where p.role = 'parent' and p.status = 'approved' and p.email is not null
      and (cardinality(new.audience_states) = 0 or exists (
        select 1 from public.intake_forms i where i.user_id = p.id and i.state = any(new.audience_states)))
  ), ins as (
    insert into public.email_outbox (to_email, subject, body, kind)
    select r.email, new.kind || ': ' || new.title,
      'Hello ' || coalesce(nullif(split_part(coalesce(r.full_name,''), ' ', 1), ''), 'there') || ',' || E'\n\n' ||
      'Amy Catling is hosting an event.' || E'\n\n' || new.title || E'\n' ||
      'When: ' || whenx || ' (' || new.duration_min || ' minutes)' || E'\n' ||
      'How: ' || new.format || E'\n' ||
      case when new.format = 'Online' then 'Link: ' when new.format = 'Phone' then 'Call: ' else 'Where: ' end || new.location || E'\n\n' ||
      new.details || E'\n\n' || 'See all upcoming events: ' || coalesce(site,'') || '#events', 'event'
    from r returning 1)
  select count(*) into n from ins;
  update public.events set recipient_count = n where id = new.id;
  return new;
end $$;
drop trigger if exists on_event_created on public.events;
create trigger on_event_created after insert on public.events
  for each row execute function private.notify_new_event();


-- ===== Plan for each child (Light, Middle or Full; no row = Undecided) =====
create table if not exists public.child_plans (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  child text not null check (char_length(btrim(child)) between 1 and 100),
  plan_tier text not null check (plan_tier in ('Light','Middle','Full')),
  updated_at timestamptz not null default now(),
  unique (user_id, child)
);
alter table public.child_plans enable row level security;
revoke all on table public.child_plans from anon, authenticated;
grant select, insert, update, delete on table public.child_plans to authenticated;
create policy "child plans select own or admin" on public.child_plans for select to authenticated
  using ((select private.is_admin()) or user_id = (select auth.uid()));
create policy "child plans insert admin" on public.child_plans for insert to authenticated
  with check ((select private.is_admin()));
create policy "child plans update admin" on public.child_plans for update to authenticated
  using ((select private.is_admin())) with check ((select private.is_admin()));
create policy "child plans delete admin" on public.child_plans for delete to authenticated
  using ((select private.is_admin()));
create index if not exists child_plans_user_idx on public.child_plans (user_id);


-- ===== Events: edit, cancel notices, and test emails =====
create or replace function private.queue_event_mail(ev public.events, subj text, intro text, tail text) returns integer
language plpgsql security definer set search_path = '' as $$
declare site text; n integer; whenx text;
begin
  select value into site from public.app_settings where key = 'site_url';
  whenx := to_char(ev.starts_at at time zone 'America/New_York', 'FMDay, FMMonth FMDD "at" FMHH12:MI AM') || ' Eastern Time';
  with r as (
    select distinct p.email, p.full_name from public.profiles p
    where p.role = 'parent' and p.status = 'approved' and p.email is not null
      and (cardinality(ev.audience_states) = 0 or exists (
        select 1 from public.intake_forms i where i.user_id = p.id and i.state = any(ev.audience_states)))
  ), ins as (
    insert into public.email_outbox (to_email, subject, body, kind)
    select r.email, left(subj || ev.kind || ': ' || ev.title, 300),
      'Hello ' || coalesce(nullif(split_part(coalesce(r.full_name,''), ' ', 1), ''), 'there') || ',' || E'\n\n' ||
      intro || E'\n\n' || ev.title || E'\n' ||
      'When: ' || whenx || ' (' || ev.duration_min || ' minutes)' || E'\n' ||
      'How: ' || ev.format || E'\n' ||
      case when ev.format = 'Online' then 'Link: ' when ev.format = 'Phone' then 'Call: ' else 'Where: ' end || ev.location || E'\n\n' ||
      ev.details || E'\n\n' || tail || coalesce(site,'') || '#events', 'event'
    from r returning 1)
  select count(*) into n from ins;
  return n;
end $$;
revoke all on function private.queue_event_mail(public.events, text, text, text) from public, anon, authenticated;

create or replace function private.notify_event_updated() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.starts_at < now() then return new; end if;
  perform private.queue_event_mail(new, 'Updated: ', 'Amy changed the details of this event. Here are the latest details.', 'See all upcoming events: ');
  return new;
end $$;
revoke all on function private.notify_event_updated() from public, anon, authenticated;
drop trigger if exists on_event_updated on public.events;
create trigger on_event_updated after update of title, kind, starts_at, duration_min, format, location, details on public.events
  for each row when (old.title is distinct from new.title or old.kind is distinct from new.kind or old.starts_at is distinct from new.starts_at
    or old.duration_min is distinct from new.duration_min or old.format is distinct from new.format
    or old.location is distinct from new.location or old.details is distinct from new.details)
  execute function private.notify_event_updated();

create or replace function private.notify_event_cancelled() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if old.starts_at > now() then
    perform private.queue_event_mail(old, 'Cancelled: ', 'Amy has cancelled this event. You do not need to do anything.', 'See other upcoming events: ');
  end if;
  return old;
end $$;
revoke all on function private.notify_event_cancelled() from public, anon, authenticated;
drop trigger if exists on_event_cancelled on public.events;
create trigger on_event_cancelled after delete on public.events for each row execute function private.notify_event_cancelled();

grant update (title, kind, starts_at, duration_min, format, location, details) on table public.events to authenticated;
create policy "events update admin" on public.events for update to authenticated
  using ((select private.is_admin())) with check ((select private.is_admin()));

create or replace function public.queue_test_email(p_subject text, p_body text) returns void
language plpgsql security definer set search_path = '' as $$
declare em text;
begin
  if not (select private.is_admin()) then raise exception 'not allowed'; end if;
  select email into em from public.profiles where id = (select auth.uid());
  if em is null then raise exception 'no email'; end if;
  insert into public.email_outbox (to_email, subject, body, kind)
  values (em, left('Test: ' || coalesce(p_subject,''), 300), left(coalesce(p_body,''), 5000), 'test');
end $$;
revoke all on function public.queue_test_email(text, text) from public, anon;
grant execute on function public.queue_test_email(text, text) to authenticated;
