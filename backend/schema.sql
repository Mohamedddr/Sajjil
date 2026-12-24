-- =====================================================================
-- Sajjil (سجّل) — Unified Production Schema (Supabase / PostgreSQL)
-- Covers Phases 1–4 in ONE clean, ordered SQL file:
--   • Multi-tenant catalog (Universities -> Faculties -> Departments)
--   • Unified User Profiles (student | assistant | doctor) + Role Upgrade Requests
--   • Row-Level Sync (UUIDs, updated_at, soft deletes) — no JSON blob overwrites!
--   • Hybrid Attendance (BLE + Rotating Dynamic QR + Device Binding)
--   • TAs/Assistants granular permissions per subject (RBAC)
--   • Excel Grade Sheets, Bonus/Minus + Appeals, Excuses, Surveys, Courses
--   • Research Hub (أبحاثي) with multi-author collaboration
--   • Remote Control, Ads (impressions/clicks), Payments, Support, Audit Log
--   • Per-Doctor JSON Archive Export RPC + Apple-compliant account deletion
--
-- Run once in: Supabase Dashboard -> SQL Editor -> New query -> Run
-- =====================================================================

create extension if not exists pgcrypto;

-- ---------------------------------------------------------------------
-- 1. CATALOG (Universities -> Faculties -> Departments)
-- ---------------------------------------------------------------------
create table if not exists public.universities (
  id         uuid primary key default gen_random_uuid(),
  name_ar    text not null,
  name_en    text not null default '',
  country    text not null default 'EG',
  verified   boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  deleted    boolean not null default false
);

create table if not exists public.faculties (
  id            uuid primary key default gen_random_uuid(),
  university_id uuid not null references public.universities(id) on delete cascade,
  name_ar       text not null,
  name_en       text not null default '',
  updated_at    timestamptz not null default now(),
  deleted       boolean not null default false
);

create table if not exists public.departments (
  id         uuid primary key default gen_random_uuid(),
  faculty_id uuid not null references public.faculties(id) on delete cascade,
  name_ar    text not null,
  name_en    text not null default '',
  updated_at timestamptz not null default now(),
  deleted    boolean not null default false
);

-- ---------------------------------------------------------------------
-- 2. PROFILES, ADMINS, STAFF RBAC & ROLE UPGRADES
-- ---------------------------------------------------------------------
create table if not exists public.profiles (
  id             uuid primary key references auth.users(id) on delete cascade,
  full_name      text not null default '',
  email          text not null default '',
  role           text not null default 'student'
                   check (role in ('student', 'assistant', 'doctor')),
  academic_id    text not null default '',          -- Student/Staff ID (digits)
  academic_title text not null default '',          -- e.g. Prof., Dr., Eng.
  university_id  uuid references public.universities(id) on delete set null,
  faculty_id     uuid references public.faculties(id) on delete set null,
  department_id  uuid references public.departments(id) on delete set null,
  device_tag     text not null default '',          -- Bound device fingerprint hash
  avatar_url     text not null default '',
  bio            text not null default '',
  lang           text not null default 'ar' check (lang in ('ar', 'en')),
  plan           text not null default 'free' check (plan in ('free', 'pro', 'institution')),
  free_until     date,
  status         text not null default 'active' check (status in ('active', 'suspended')),
  created_at     timestamptz not null default now(),
  updated_at     timestamptz not null default now()
);

-- Super admins (managed via SQL Editor only)
create table if not exists public.admins (
  user_id uuid primary key references auth.users(id) on delete cascade,
  added_at timestamptz not null default now()
);

-- Staff sub-admins with granular permissions
create table if not exists public.staff_members (
  user_id     uuid primary key references auth.users(id) on delete cascade,
  display_name text not null default '',
  can_view    boolean not null default true,
  can_manage  boolean not null default false,
  can_finance boolean not null default false,
  can_support boolean not null default false,
  active      boolean not null default true,
  created_at  timestamptz not null default now()
);

-- Future workflow: Student -> Assistant (TA) -> Doctor with college approval
create table if not exists public.role_upgrade_requests (
  id             uuid primary key default gen_random_uuid(),
  user_id        uuid not null references auth.users(id) on delete cascade,
  current_role   text not null,
  requested_role text not null check (requested_role in ('assistant', 'doctor')),
  university_id  uuid references public.universities(id) on delete set null,
  faculty_id     uuid references public.faculties(id) on delete set null,
  evidence_note  text not null default '',
  evidence_url   text not null default '',
  status         text not null default 'pending' check (status in ('pending', 'approved', 'rejected')),
  reviewed_by    uuid references auth.users(id) on delete set null,
  review_note    text not null default '',
  created_at     timestamptz not null default now(),
  updated_at     timestamptz not null default now()
);

create or replace function public.is_admin() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.admins where user_id = auth.uid());
$$;

create or replace function public.is_staff(perm text default 'view') returns boolean
language sql stable security definer set search_path = public as $$
  select public.is_admin() or exists (
    select 1 from public.staff_members s
    where s.user_id = auth.uid() and s.active = true and (
      (perm = 'view'    and s.can_view)    or
      (perm = 'manage'  and s.can_manage)  or
      (perm = 'finance' and s.can_finance) or
      (perm = 'support' and s.can_support)
    )
  );
$$;

create or replace function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into public.profiles (id, full_name, email, role)
  values (
    new.id,
    coalesce(new.raw_user_meta_data->>'full_name', ''),
    coalesce(new.email, ''),
    case
      when (new.raw_user_meta_data->>'role') in ('student','assistant','doctor')
        then new.raw_user_meta_data->>'role'
      else 'student'
    end
  )
  on conflict (id) do nothing;
  return new;
end;
$$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_user();

-- ---------------------------------------------------------------------
-- 3. SUBJECTS, ASSISTANTS (RBAC), ENROLLMENTS, SESSIONS & ATTENDANCE
-- ---------------------------------------------------------------------
create table if not exists public.subjects (
  id            uuid primary key default gen_random_uuid(),
  owner         uuid not null default auth.uid() references auth.users(id) on delete cascade,
  university_id uuid references public.universities(id) on delete set null,
  faculty_id    uuid references public.faculties(id) on delete set null,
  name          text not null,
  code          text not null,
  term          text not null default '',
  updated_at    timestamptz not null default now(),
  deleted       boolean not null default false
);

-- Assistants / TAs granted scoped access to a doctor's subject
create table if not exists public.subject_assistants (
  subject_id      uuid not null references public.subjects(id) on delete cascade,
  assistant_id    uuid not null references auth.users(id) on delete cascade,
  can_scan        boolean not null default true,
  can_manual_mark boolean not null default true,
  can_grades      boolean not null default false,
  can_export      boolean not null default false,
  added_at        timestamptz not null default now(),
  primary key (subject_id, assistant_id)
);

-- Enrolled students per subject (supports any-length numeric university ID)
create table if not exists public.enrollments (
  subject_id       uuid not null references public.subjects(id) on delete cascade,
  student_id       text not null,
  student_user_id  uuid references auth.users(id) on delete set null,
  name             text not null,
  bound_device_tag text not null default '',
  updated_at       timestamptz not null default now(),
  deleted          boolean not null default false,
  primary key (subject_id, student_id)
);

create table if not exists public.sessions (
  id         uuid primary key default gen_random_uuid(),
  owner      uuid not null default auth.uid() references auth.users(id) on delete cascade,
  subject_id uuid not null references public.subjects(id) on delete cascade,
  code       text not null,                          -- 4-digit lecture code
  secret     text not null default '',               -- HMAC secret for 10s rotating QR
  mode       text not null default 'hybrid' check (mode in ('ble','qr','hybrid')),
  started_at timestamptz not null default now(),
  ended_at   timestamptz,
  note       text not null default '',
  updated_at timestamptz not null default now(),
  deleted    boolean not null default false
);

create table if not exists public.attendance (
  session_id uuid not null references public.sessions(id) on delete cascade,
  student_id text not null,
  marked_by  uuid references auth.users(id) on delete set null,
  method     text not null default 'ble' check (method in ('ble','qr','manual')),
  device_tag text not null default '',
  marked_at  timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (session_id, student_id)
);

-- ---------------------------------------------------------------------
-- 4. GRADES (Excel upload & matching), ADJUSTMENTS & APPEALS, EXCUSES
-- ---------------------------------------------------------------------
create table if not exists public.grade_sheets (
  id         uuid primary key default gen_random_uuid(),
  subject_id uuid not null references public.subjects(id) on delete cascade,
  owner      uuid not null default auth.uid() references auth.users(id) on delete cascade,
  title      text not null,                          -- e.g. Midterm, Quiz 1
  max_score  numeric(6,2) not null default 100,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  deleted    boolean not null default false
);

create table if not exists public.grade_entries (
  sheet_id   uuid not null references public.grade_sheets(id) on delete cascade,
  student_id text not null,
  score      numeric(6,2),
  note       text not null default '',
  updated_at timestamptz not null default now(),
  primary key (sheet_id, student_id)
);

create table if not exists public.adjustments (
  id         uuid primary key default gen_random_uuid(),
  subject_id uuid not null references public.subjects(id) on delete cascade,
  student_id text not null,
  created_by uuid not null default auth.uid() references auth.users(id) on delete cascade,
  points     integer not null,                       -- +bonus / -penalty
  reason     text not null default '',
  appeal     text not null default '',
  status     text not null default 'active' check (status in ('active','appealed','resolved','cancelled')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  deleted    boolean not null default false
);

create table if not exists public.excuses (
  id         uuid primary key default gen_random_uuid(),
  subject_id uuid not null references public.subjects(id) on delete cascade,
  session_id uuid references public.sessions(id) on delete set null,
  student_id text not null,
  user_id    uuid references auth.users(id) on delete set null,
  details    text not null,
  proof_url  text not null default '',
  status     text not null default 'pending' check (status in ('pending','approved','rejected')),
  reply      text not null default '',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

-- ---------------------------------------------------------------------
-- 5. SURVEYS, COURSES, RESEARCH HUB (أبحاثي), NOTIFICATIONS, SUPPORT
-- ---------------------------------------------------------------------
create table if not exists public.surveys (
  id         uuid primary key default gen_random_uuid(),
  subject_id uuid not null references public.subjects(id) on delete cascade,
  owner      uuid not null default auth.uid() references auth.users(id) on delete cascade,
  title      text not null,
  questions  jsonb not null default '[]'::jsonb,
  active     boolean not null default true,
  closes_at  timestamptz,
  created_at timestamptz not null default now()
);

create table if not exists public.survey_responses (
  survey_id  uuid not null references public.surveys(id) on delete cascade,
  student_id text not null,
  answers    jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  primary key (survey_id, student_id)
);

-- Student courses catalog (Phase 3)
create table if not exists public.courses (
  id          uuid primary key default gen_random_uuid(),
  faculty_id  uuid references public.faculties(id) on delete set null,
  title       text not null,
  description text not null default '',
  url         text not null default '',
  is_active   boolean not null default true,
  created_at  timestamptz not null default now()
);

-- Research Hub: أبحاثي (Phase 4 & 5: social feed, multi-author, labs, 27/30 star verification!)
create table if not exists public.research_projects (
  id             uuid primary key default gen_random_uuid(),
  owner          uuid not null default auth.uid() references auth.users(id) on delete cascade,
  university_id  uuid references public.universities(id) on delete set null,
  faculty_id     uuid references public.faculties(id) on delete set null,
  title          text not null,
  abstract       text not null default '',
  lab_name       text not null default '',
  paper_url      text not null default '',
  tags           text[] not null default '{}',
  status         text not null default 'open' check (status in ('draft','open','verified','published','archived')),
  verified_badge boolean not null default false,
  review_count   int not null default 0,
  total_stars    int not null default 0,
  avg_stars      numeric(4,2) not null default 0,
  verified_at    timestamptz,
  created_at     timestamptz not null default now(),
  updated_at     timestamptz not null default now()
);

-- Verified doctor peer reviews: each distinct verified doctor gives 1..10 stars
-- Auto-verified once >= 3 distinct verified doctors score >= 27 total AND avg >= 9.0!
create table if not exists public.research_reviews (
  id          uuid primary key default gen_random_uuid(),
  research_id uuid not null references public.research_projects(id) on delete cascade,
  doctor_id   uuid not null references auth.users(id) on delete cascade,
  stars       int not null check (stars between 1 and 10),
  comment     text not null default '',
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  unique (research_id, doctor_id)
);

-- University-level admins (each university manages its own faculties & verified users)
create table if not exists public.university_admins (
  university_id uuid not null references public.universities(id) on delete cascade,
  user_id       uuid not null references auth.users(id) on delete cascade,
  added_at      timestamptz not null default now(),
  primary key (university_id, user_id)
);

-- Auto-recalculate research score & award "Verified" badge on 27/30 (avg >= 9.0, >= 3 doctors)
create or replace function public.recalc_research_verification() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  v_rid uuid := coalesce(new.research_id, old.research_id);
  v_cnt int;
  v_sum int;
  v_avg numeric(4,2);
begin
  select count(*), coalesce(sum(r.stars), 0), coalesce(round(avg(r.stars), 2), 0)
    into v_cnt, v_sum, v_avg
  from public.research_reviews r
  join public.profiles p on p.id = r.doctor_id
  where r.research_id = v_rid
    and p.role = 'doctor'
    and p.status = 'active';

  update public.research_projects
  set review_count   = v_cnt,
      total_stars    = v_sum,
      avg_stars      = v_avg,
      verified_badge = (v_cnt >= 3 and v_sum >= 27 and v_avg >= 9.0),
      status         = case when (v_cnt >= 3 and v_sum >= 27 and v_avg >= 9.0) then 'verified' else status end,
      verified_at    = case when (v_cnt >= 3 and v_sum >= 27 and v_avg >= 9.0) then coalesce(verified_at, now()) else null end,
      updated_at     = now()
  where id = v_rid;

  return coalesce(new, old);
end;
$$;

drop trigger if exists trg_research_reviews_recalc on public.research_reviews;
create trigger trg_research_reviews_recalc
  after insert or update or delete on public.research_reviews
  for each row execute function public.recalc_research_verification();

-- Enforce that only verified doctors (and NOT the paper's own author/member) can review
create or replace function public.guard_research_review() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if not exists (
    select 1 from public.profiles p
    where p.id = new.doctor_id and p.role = 'doctor' and p.status = 'active'
  ) then
    raise exception 'Only active verified doctors can score research papers';
  end if;
  if exists (
    select 1 from public.research_projects rp
    where rp.id = new.research_id and rp.owner = new.doctor_id
  ) then
    raise exception 'Conflict of interest: author cannot rate their own paper';
  end if;
  return new;
end;
$$;

drop trigger if exists trg_guard_research_review on public.research_reviews;
create trigger trg_guard_research_review
  before insert or update on public.research_reviews
  for each row execute function public.guard_research_review();

create table if not exists public.research_members (
  research_id uuid not null references public.research_projects(id) on delete cascade,
  user_id     uuid not null references auth.users(id) on delete cascade,
  role        text not null default 'coauthor' check (role in ('lead','coauthor','assistant','reviewer')),
  joined_at   timestamptz not null default now(),
  primary key (research_id, user_id)
);

create table if not exists public.notifications (
  id         uuid primary key default gen_random_uuid(),
  user_id    uuid not null references auth.users(id) on delete cascade,
  kind       text not null default 'system',         -- system | survey | excuse | support | upgrade
  title      text not null,
  body       text not null default '',
  is_read    boolean not null default false,
  created_at timestamptz not null default now()
);

create table if not exists public.support_tickets (
  id         uuid primary key default gen_random_uuid(),
  user_id    uuid references auth.users(id) on delete set null,
  role       text not null default 'student',
  subject    text not null,
  status     text not null default 'open' check (status in ('open','answered','closed')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.support_messages (
  id         uuid primary key default gen_random_uuid(),
  ticket_id  uuid not null references public.support_tickets(id) on delete cascade,
  sender_id  uuid references auth.users(id) on delete set null,
  is_staff   boolean not null default false,
  body       text not null,
  created_at timestamptz not null default now()
);

-- ---------------------------------------------------------------------
-- 6. PLATFORM OPS: REMOTE CONFIG, ADS, PAYMENTS, ARCHIVES, AUDIT LOG
-- ---------------------------------------------------------------------
create table if not exists public.app_config (
  platform     text primary key check (platform in ('android','ios','windows','all')),
  locked       boolean not null default false,
  lock_message text not null default '',
  min_build    int not null default 1,
  update_url   text not null default '',
  notice       text not null default '',
  features     jsonb not null default '{}'::jsonb,
  updated_at   timestamptz not null default now()
);

create table if not exists public.ads (
  id         text primary key,
  active     boolean not null default false,
  ad_type    text not null default 'text' check (ad_type in ('text','image','video')),
  text       text not null default '',
  media_url  text not null default '',
  target_url text not null default '',
  updated_at timestamptz not null default now()
);

create table if not exists public.ad_events (
  id         bigserial primary key,
  ad_id      text not null references public.ads(id) on delete cascade,
  event_type text not null check (event_type in ('impression','click')),
  created_at timestamptz not null default now()
);

create table if not exists public.payments (
  id         uuid primary key default gen_random_uuid(),
  user_id    uuid not null references auth.users(id) on delete cascade,
  amount     numeric(10,2) not null,
  currency   text not null default 'EGP',
  method     text not null default 'vodafone_cash',  -- vodafone_cash | instapay | paymob | fawry
  reference  text not null default '',
  note       text not null default '',
  paid_at    date not null default current_date,
  created_at timestamptz not null default now()
);

create table if not exists public.archives (
  id         uuid primary key default gen_random_uuid(),
  doctor_id  uuid not null references auth.users(id) on delete cascade,
  label      text not null,
  payload    jsonb not null,
  created_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now()
);

create table if not exists public.audit_logs (
  id         bigserial primary key,
  actor_id   uuid references auth.users(id) on delete set null,
  action     text not null,
  target     text not null default '',
  details    jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);

-- ---------------------------------------------------------------------
-- 7. PERFORMANCE INDEXES (ready for 800+ concurrent students)
-- ---------------------------------------------------------------------
create index if not exists idx_subjects_owner        on public.subjects(owner);
create index if not exists idx_enrollments_student   on public.enrollments(student_id);
create index if not exists idx_sessions_subject      on public.sessions(subject_id, started_at desc);
create index if not exists idx_attendance_session    on public.attendance(session_id);
create index if not exists idx_attendance_student    on public.attendance(student_id);
create index if not exists idx_excuses_subject       on public.excuses(subject_id, status);
create index if not exists idx_notifications_user    on public.notifications(user_id, is_read, created_at desc);
create index if not exists idx_ad_events_ad          on public.ad_events(ad_id, event_type);

-- ---------------------------------------------------------------------
-- 8. ROW LEVEL SECURITY (Strict Multi-Tenant Isolation)
-- ---------------------------------------------------------------------
alter table public.universities          enable row level security;
alter table public.faculties             enable row level security;
alter table public.departments           enable row level security;
alter table public.profiles              enable row level security;
alter table public.admins                enable row level security;
alter table public.staff_members         enable row level security;
alter table public.role_upgrade_requests enable row level security;
alter table public.subjects              enable row level security;
alter table public.subject_assistants    enable row level security;
alter table public.enrollments           enable row level security;
alter table public.sessions              enable row level security;
alter table public.attendance            enable row level security;
alter table public.grade_sheets          enable row level security;
alter table public.grade_entries         enable row level security;
alter table public.adjustments           enable row level security;
alter table public.excuses               enable row level security;
alter table public.surveys               enable row level security;
alter table public.survey_responses      enable row level security;
alter table public.courses               enable row level security;
alter table public.research_projects     enable row level security;
alter table public.research_members      enable row level security;
alter table public.research_reviews      enable row level security;
alter table public.university_admins     enable row level security;
alter table public.notifications         enable row level security;
alter table public.support_tickets       enable row level security;
alter table public.support_messages      enable row level security;
alter table public.app_config            enable row level security;
alter table public.ads                   enable row level security;
alter table public.ad_events             enable row level security;
alter table public.payments              enable row level security;
alter table public.archives              enable row level security;
alter table public.audit_logs            enable row level security;

-- Helper: can current user access a subject (owner OR assigned assistant)?
create or replace function public.has_subject_access(p_subject_id uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.subjects s
    where s.id = p_subject_id and s.owner = auth.uid()
  ) or exists (
    select 1 from public.subject_assistants a
    where a.subject_id = p_subject_id and a.assistant_id = auth.uid()
  );
$$;

-- Catalog & App Config & Active Ads: public read, admin write
create policy cat_uni_read   on public.universities for select using (true);
create policy cat_uni_admin  on public.universities for all    using (public.is_staff('manage')) with check (public.is_staff('manage'));
create policy cat_fac_read   on public.faculties    for select using (true);
create policy cat_fac_admin  on public.faculties    for all    using (public.is_staff('manage')) with check (public.is_staff('manage'));
create policy cat_dep_read   on public.departments  for select using (true);
create policy cat_dep_admin  on public.departments  for all    using (public.is_staff('manage')) with check (public.is_staff('manage'));
create policy cfg_read       on public.app_config   for select using (true);
create policy cfg_admin      on public.app_config   for all    using (public.is_staff('manage')) with check (public.is_staff('manage'));
create policy ads_read       on public.ads          for select using (active = true or public.is_staff('manage'));
create policy ads_admin      on public.ads          for all    using (public.is_staff('manage')) with check (public.is_staff('manage'));
create policy ad_ev_insert   on public.ad_events    for insert with check (true);
create policy ad_ev_admin    on public.ad_events    for select using (public.is_staff('view'));
create policy courses_read   on public.courses      for select using (is_active = true or public.is_staff('manage'));
create policy courses_admin  on public.courses      for all    using (public.is_staff('manage')) with check (public.is_staff('manage'));

-- Profiles: users read/update own safe fields (plan/role/status protected via trigger below)
create policy prof_select on public.profiles for select using (id = auth.uid() or public.is_staff('view'));
create policy prof_update_own on public.profiles for update using (id = auth.uid()) with check (id = auth.uid());
create policy prof_admin_all  on public.profiles for all    using (public.is_staff('manage')) with check (public.is_staff('manage'));

-- Prevent non-admins from self-promoting role/plan/status!
create or replace function public.protect_profile_fields() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if not public.is_admin() then
    new.role       := old.role;
    new.plan       := old.plan;
    new.free_until := old.free_until;
    new.status     := old.status;
  end if;
  new.updated_at := now();
  return new;
end;
$$;
drop trigger if exists trg_protect_profile on public.profiles;
create trigger trg_protect_profile before update on public.profiles
  for each row execute function public.protect_profile_fields();

-- Role upgrade requests
create policy req_own_read   on public.role_upgrade_requests for select using (user_id = auth.uid() or public.is_staff('manage'));
create policy req_own_insert on public.role_upgrade_requests for insert with check (user_id = auth.uid());
create policy req_admin_upd  on public.role_upgrade_requests for update using (public.is_staff('manage')) with check (public.is_staff('manage'));

-- Teaching tables (owner OR assigned assistant)
create policy subj_rw on public.subjects for all
  using (owner = auth.uid() or public.has_subject_access(id) or public.is_staff('view'))
  with check (owner = auth.uid());
create policy asst_rw on public.subject_assistants for all
  using (exists (select 1 from public.subjects s where s.id = subject_id and s.owner = auth.uid()) or assistant_id = auth.uid())
  with check (exists (select 1 from public.subjects s where s.id = subject_id and s.owner = auth.uid()));
create policy enr_rw on public.enrollments for all
  using (public.has_subject_access(subject_id) or student_user_id = auth.uid())
  with check (public.has_subject_access(subject_id));
create policy sess_rw on public.sessions for all
  using (public.has_subject_access(subject_id))
  with check (public.has_subject_access(subject_id));
create policy att_rw on public.attendance for all
  using (exists (select 1 from public.sessions s where s.id = session_id and public.has_subject_access(s.subject_id)))
  with check (exists (select 1 from public.sessions s where s.id = session_id and public.has_subject_access(s.subject_id)));
create policy gsheet_rw on public.grade_sheets for all
  using (public.has_subject_access(subject_id))
  with check (public.has_subject_access(subject_id));
create policy gentry_rw on public.grade_entries for all
  using (exists (select 1 from public.grade_sheets g where g.id = sheet_id and public.has_subject_access(g.subject_id)))
  with check (exists (select 1 from public.grade_sheets g where g.id = sheet_id and public.has_subject_access(g.subject_id)));
create policy adj_rw on public.adjustments for all
  using (public.has_subject_access(subject_id))
  with check (public.has_subject_access(subject_id));
create policy exc_rw on public.excuses for all
  using (public.has_subject_access(subject_id) or user_id = auth.uid())
  with check (user_id = auth.uid() or public.has_subject_access(subject_id));
create policy srv_rw on public.surveys for all
  using (public.has_subject_access(subject_id) or active = true)
  with check (public.has_subject_access(subject_id));
create policy srv_res_rw on public.survey_responses for all
  using (exists (select 1 from public.surveys s where s.id = survey_id and public.has_subject_access(s.subject_id)))
  with check (true);

-- Research Hub
create policy res_proj_rw on public.research_projects for all
  using (owner = auth.uid() or status = 'published' or exists (select 1 from public.research_members m where m.research_id = id and m.user_id = auth.uid()))
  with check (owner = auth.uid());
create policy res_mem_rw on public.research_members for all
  using (user_id = auth.uid() or exists (select 1 from public.research_projects r where r.id = research_id and r.owner = auth.uid()))
  with check (exists (select 1 from public.research_projects r where r.id = research_id and r.owner = auth.uid()));
create policy res_rev_read on public.research_reviews for select using (true);
create policy res_rev_write on public.research_reviews for all
  using (doctor_id = auth.uid() or public.is_staff('manage'))
  with check (doctor_id = auth.uid());
create policy uni_adm_read on public.university_admins for select
  using (user_id = auth.uid() or public.is_staff('manage'));
create policy uni_adm_write on public.university_admins for all
  using (public.is_admin()) with check (public.is_admin());

-- Notifications & Support
create policy notif_own on public.notifications for all using (user_id = auth.uid()) with check (user_id = auth.uid() or public.is_staff('support'));
create policy tkt_rw on public.support_tickets for all using (user_id = auth.uid() or public.is_staff('support')) with check (user_id = auth.uid() or public.is_staff('support'));
create policy tkt_msg_rw on public.support_messages for all
  using (exists (select 1 from public.support_tickets t where t.id = ticket_id and (t.user_id = auth.uid() or public.is_staff('support'))))
  with check (exists (select 1 from public.support_tickets t where t.id = ticket_id and (t.user_id = auth.uid() or public.is_staff('support'))));

-- Finance / Archives / Audit
create policy pay_admin on public.payments for all using (public.is_staff('finance')) with check (public.is_staff('finance'));
create policy pay_own   on public.payments for select using (user_id = auth.uid());
create policy arch_rw   on public.archives for all using (doctor_id = auth.uid() or public.is_staff('manage')) with check (public.is_staff('manage'));
create policy audit_rd  on public.audit_logs for select using (public.is_staff('view'));
create policy audit_in  on public.audit_logs for insert with check (public.is_staff('view'));

-- ---------------------------------------------------------------------
-- 9. ADMIN RPCs: OVERVIEW + PER-DOCTOR ARCHIVE EXPORT + ACCOUNT DELETE
-- ---------------------------------------------------------------------
create or replace function public.admin_overview_stats() returns jsonb
language sql stable security definer set search_path = public as $$
  select case when public.is_staff('view') then jsonb_build_object(
    'students',    (select count(*) from public.profiles where role = 'student'),
    'assistants',  (select count(*) from public.profiles where role = 'assistant'),
    'doctors',     (select count(*) from public.profiles where role = 'doctor'),
    'paid_users',  (select count(*) from public.profiles where plan <> 'free'),
    'subjects',    (select count(*) from public.subjects where not deleted),
    'lectures',    (select count(*) from public.sessions where not deleted),
    'attendance',  (select count(*) from public.attendance),
    'pending_upgrades', (select count(*) from public.role_upgrade_requests where status = 'pending'),
    'open_tickets',     (select count(*) from public.support_tickets where status = 'open'),
    'revenue_egp',      (select coalesce(sum(amount), 0) from public.payments)
  ) else null end;
$$;

-- Unfinished feature from Claude: Downloadable full JSON archive per doctor!
create or replace function public.admin_export_doctor_bundle(p_doctor_id uuid) returns jsonb
language plpgsql security definer set search_path = public as $$
declare result jsonb;
begin
  if not public.is_staff('manage') and auth.uid() <> p_doctor_id then
    raise exception 'forbidden';
  end if;

  select jsonb_build_object(
    'exported_at', now(),
    'doctor',      (select to_jsonb(p) from public.profiles p where p.id = p_doctor_id),
    'subjects',    coalesce((select jsonb_agg(s) from public.subjects s where s.owner = p_doctor_id), '[]'::jsonb),
    'assistants',  coalesce((select jsonb_agg(a) from public.subject_assistants a join public.subjects s on s.id = a.subject_id where s.owner = p_doctor_id), '[]'::jsonb),
    'enrollments', coalesce((select jsonb_agg(e) from public.enrollments e join public.subjects s on s.id = e.subject_id where s.owner = p_doctor_id), '[]'::jsonb),
    'sessions',    coalesce((select jsonb_agg(ss) from public.sessions ss where ss.owner = p_doctor_id), '[]'::jsonb),
    'attendance',  coalesce((select jsonb_agg(at) from public.attendance at join public.sessions ss on ss.id = at.session_id where ss.owner = p_doctor_id), '[]'::jsonb),
    'grades',      coalesce((select jsonb_agg(ge) from public.grade_entries ge join public.grade_sheets gs on gs.id = ge.sheet_id where gs.owner = p_doctor_id), '[]'::jsonb),
    'adjustments', coalesce((select jsonb_agg(ad) from public.adjustments ad join public.subjects s on s.id = ad.subject_id where s.owner = p_doctor_id), '[]'::jsonb),
    'excuses',     coalesce((select jsonb_agg(ex) from public.excuses ex join public.subjects s on s.id = ex.subject_id where s.owner = p_doctor_id), '[]'::jsonb)
  ) into result;

  insert into public.archives (doctor_id, label, payload, created_by)
  values (p_doctor_id, 'Export ' || to_char(now(), 'YYYY-MM-DD HH24:MI'), result, auth.uid());

  return result;
end;
$$;

-- Apple App Store 5.1.1(v): Self-service account deletion
create or replace function public.delete_my_account() returns void
language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'not authenticated'; end if;
  delete from auth.users where id = auth.uid();
end;
$$;

revoke all on function public.admin_overview_stats() from public, anon;
revoke all on function public.admin_export_doctor_bundle(uuid) from public, anon;
revoke all on function public.delete_my_account() from public, anon;
grant execute on function public.admin_overview_stats() to authenticated;
grant execute on function public.admin_export_doctor_bundle(uuid) to authenticated;
grant execute on function public.delete_my_account() to authenticated;

-- ---------------------------------------------------------------------
-- 10. SIGNAL v2 PROTOCOL (BR + Rotating Token + Multi-Hop + Delayed Proof)
--     Exact implementation of Radar Prof Network Map:
--       • AT mode (codes 1000–4999): Offline Student -> Doctor BLE (250ms, 5m)
--       • BR mode (codes 5000–9999): Doctor -> Students BLE every 12s
--         packet = BR + code + hop + token (HMAC)
--         Student saves proof offline & relays at low power (hop+1, max_hops, 60s)
--       • Delayed offline proof upload within proof_window_hours (12/24/48/168/336h)
--       • Deleted-student blacklist prevents auto-re-adding on pull
-- ---------------------------------------------------------------------
alter table public.sessions
  add column if not exists max_hops           int not null default 2 check (max_hops between 0 and 4),
  add column if not exists proof_window_hours int not null default 48 check (proof_window_hours between 1 and 336),
  add column if not exists live_active        boolean not null default false,
  add column if not exists rotation_seconds   int not null default 12;

create table if not exists public.live_proofs (
  id          uuid primary key default gen_random_uuid(),
  session_id  uuid not null references public.sessions(id) on delete cascade,
  student_id  text not null,
  user_id     uuid references auth.users(id) on delete set null,
  device_tag  text not null default '',
  hop         int not null default 0 check (hop between 0 and 4),
  slot        bigint not null,
  token       text not null,
  verified    boolean not null default false,
  captured_at timestamptz not null default now(),
  uploaded_at timestamptz not null default now(),
  unique (session_id, student_id)
);

-- Blacklist of students manually removed by the doctor during a session
-- so repeated pull() calls do NOT re-insert them.
create table if not exists public.removed_attendance (
  session_id uuid not null references public.sessions(id) on delete cascade,
  student_id text not null,
  removed_by uuid references auth.users(id) on delete set null,
  removed_at timestamptz not null default now(),
  primary key (session_id, student_id)
);

-- Subject share codes (student joins subject once via RPC join_share)
alter table public.subjects
  add column if not exists share_code text unique;

alter table public.live_proofs        enable row level security;
alter table public.removed_attendance enable row level security;

create policy lp_read on public.live_proofs for select
  using (user_id = auth.uid() or exists (select 1 from public.sessions s where s.id = session_id and public.has_subject_access(s.subject_id)));
create policy lp_insert on public.live_proofs for insert
  with check (user_id = auth.uid() or user_id is null);
create policy rem_att_rw on public.removed_attendance for all
  using (exists (select 1 from public.sessions s where s.id = session_id and public.has_subject_access(s.subject_id)))
  with check (exists (select 1 from public.sessions s where s.id = session_id and public.has_subject_access(s.subject_id)));

-- RPC 1: Doctor starts a live BR broadcast session (codes 5000–9999)
create or replace function public.start_live(
  p_subject_id         uuid,
  p_max_hops           int default 2,
  p_proof_window_hours int default 48
) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_code   text := lpad((5000 + floor(random() * 5000)::int)::text, 4, '0');
  v_secret text := encode(gen_random_bytes(16), 'hex');
  v_id     uuid;
begin
  if not public.has_subject_access(p_subject_id) then
    raise exception 'forbidden';
  end if;
  insert into public.sessions (owner, subject_id, code, secret, mode, max_hops, proof_window_hours, live_active, rotation_seconds, started_at)
  values (auth.uid(), p_subject_id, v_code, v_secret, 'ble', greatest(0, least(4, p_max_hops)), greatest(1, least(336, p_proof_window_hours)), true, 12, now())
  returning id into v_id;

  return jsonb_build_object(
    'session_id', v_id,
    'code', v_code,
    'secret', v_secret,
    'max_hops', p_max_hops,
    'proof_window_hours', p_proof_window_hours,
    'rotation_seconds', 12
  );
end;
$$;

-- RPC 2: Doctor stops live broadcast
create or replace function public.stop_live(p_session_id uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  update public.sessions
  set live_active = false, ended_at = now(), updated_at = now()
  where id = p_session_id and public.has_subject_access(subject_id);
end;
$$;

-- RPC 3: Student uploads offline-captured BR proof (even hours/days later!)
create or replace function public.submit_proof(
  p_session_id uuid,
  p_student_id text,
  p_code       text,
  p_slot       bigint,
  p_token      text,
  p_hop        int default 0,
  p_device_tag text default ''
) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_sess     record;
  v_expected text;
  v_deadline timestamptz;
begin
  select * into v_sess from public.sessions where id = p_session_id and not deleted;
  if not found then
    return jsonb_build_object('ok', false, 'reason', 'session_not_found');
  end if;
  if v_sess.code <> p_code then
    return jsonb_build_object('ok', false, 'reason', 'wrong_code');
  end if;
  if p_hop > v_sess.max_hops then
    return jsonb_build_object('ok', false, 'reason', 'hop_limit_exceeded');
  end if;

  -- Check delayed offline proof submission window (12h / 24h / 48h / 7d / 14d)
  v_deadline := coalesce(v_sess.ended_at, v_sess.started_at + interval '3 hours')
                + make_interval(hours => v_sess.proof_window_hours);
  if now() > v_deadline then
    return jsonb_build_object('ok', false, 'reason', 'window_expired');
  end if;

  -- Verify HMAC-SHA256 rotating token (first 10 hex chars)
  v_expected := left(encode(hmac(convert_to(v_sess.code || '|' || p_slot::text, 'UTF8'),
                                 convert_to(v_sess.secret, 'UTF8'), 'sha256'), 'hex'), 10);
  if v_expected <> lower(p_token) then
    return jsonb_build_object('ok', false, 'reason', 'invalid_token');
  end if;

  -- Respect doctor's manual deletion blacklist
  if exists (select 1 from public.removed_attendance where session_id = p_session_id and student_id = p_student_id) then
    return jsonb_build_object('ok', false, 'reason', 'removed_by_doctor');
  end if;

  insert into public.live_proofs (session_id, student_id, user_id, device_tag, hop, slot, token, verified, captured_at, uploaded_at)
  values (p_session_id, p_student_id, auth.uid(), p_device_tag, p_hop, p_slot, lower(p_token), true,
          to_timestamp(p_slot * v_sess.rotation_seconds), now())
  on conflict (session_id, student_id) do nothing;

  insert into public.attendance (session_id, student_id, method, device_tag, marked_at, updated_at)
  values (p_session_id, p_student_id, 'ble', p_device_tag,
          to_timestamp(p_slot * v_sess.rotation_seconds), now())
  on conflict (session_id, student_id) do nothing;

  return jsonb_build_object('ok', true, 'verified', true, 'hop', p_hop);
end;
$$;

-- RPC 4: Doctor polls newly verified proofs every 5s (excluding removed blacklist)
create or replace function public.pull_live_proofs(p_session_id uuid, p_since timestamptz default '1970-01-01')
returns table(student_id text, hop int, device_tag text, captured_at timestamptz, uploaded_at timestamptz)
language sql stable security definer set search_path = public as $$
  select lp.student_id, lp.hop, lp.device_tag, lp.captured_at, lp.uploaded_at
  from public.live_proofs lp
  join public.sessions s on s.id = lp.session_id
  where lp.session_id = p_session_id
    and lp.verified = true
    and lp.uploaded_at > p_since
    and public.has_subject_access(s.subject_id)
    and not exists (
      select 1 from public.removed_attendance ra
      where ra.session_id = lp.session_id and ra.student_id = lp.student_id
    )
  order by lp.uploaded_at asc;
$$;

-- RPC 5: Student joins a shared subject once using its share code
create or replace function public.join_share(p_share_code text, p_student_id text, p_name text)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_subj record;
begin
  select id, name, code into v_subj from public.subjects where upper(share_code) = upper(p_share_code) and not deleted;
  if not found then
    return jsonb_build_object('ok', false, 'reason', 'invalid_share_code');
  end if;
  insert into public.enrollments (subject_id, student_id, student_user_id, name)
  values (v_subj.id, p_student_id, auth.uid(), p_name)
  on conflict (subject_id, student_id) do update
    set student_user_id = coalesce(auth.uid(), enrollments.student_user_id), updated_at = now();
  return jsonb_build_object('ok', true, 'subject_id', v_subj.id, 'name', v_subj.name, 'code', v_subj.code);
end;
$$;

grant execute on function public.start_live(uuid, int, int) to authenticated;
grant execute on function public.stop_live(uuid) to authenticated;
grant execute on function public.submit_proof(uuid, text, text, bigint, text, int, text) to authenticated;
grant execute on function public.pull_live_proofs(uuid, timestamptz) to authenticated;
grant execute on function public.join_share(text, text, text) to authenticated;

-- ---------------------------------------------------------------------
-- 11. TWO-WAY OFFLINE MATCHING (Doctor ALSO offline during lecture!)
--     When a student uploads a BR proof before the doctor has synced the
--     session, it waits safely in pending_offline_proofs.
--     The instant the doctor reconnects and calls sync_offline_session,
--     Postgres retroactively verifies HMAC for every waiting proof,
--     marks attendance, AND notifies both the doctor and each student!
-- ---------------------------------------------------------------------
create table if not exists public.pending_offline_proofs (
  id          uuid primary key default gen_random_uuid(),
  lecture_code text not null,
  student_id  text not null,
  user_id     uuid references auth.users(id) on delete set null,
  device_tag  text not null default '',
  hop         int not null default 0 check (hop between 0 and 4),
  slot        bigint not null,
  token       text not null,
  captured_at timestamptz not null default now(),
  uploaded_at timestamptz not null default now(),
  matched     boolean not null default false,
  matched_session_id uuid references public.sessions(id) on delete set null,
  unique (lecture_code, student_id, slot, token)
);

alter table public.pending_offline_proofs enable row level security;
create policy pop_insert on public.pending_offline_proofs for insert with check (true);
create policy pop_read   on public.pending_offline_proofs for select using (user_id = auth.uid() or public.is_staff('view'));

-- Student submits proof even if the doctor's session isn't on the server yet!
create or replace function public.submit_proof_anywhere(
  p_lecture_code text,
  p_student_id   text,
  p_slot         bigint,
  p_token        text,
  p_hop          int default 0,
  p_device_tag   text default ''
) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_sess record;
  v_res  jsonb;
begin
  -- Try to match against a recent synced session with matching code
  select * into v_sess
  from public.sessions
  where code = p_lecture_code and not deleted
    and started_at > now() - interval '14 days'
  order by started_at desc
  limit 1;

  if found then
    v_res := public.submit_proof(v_sess.id, p_student_id, p_lecture_code, p_slot, p_token, p_hop, p_device_tag);
    if coalesce((v_res->>'ok')::boolean, false) then
      return jsonb_build_object('ok', true, 'state', 'confirmed', 'session_id', v_sess.id);
    end if;
  end if;

  -- Doctor hasn't synced yet: park proof safely until doctor connects
  insert into public.pending_offline_proofs (lecture_code, student_id, user_id, device_tag, hop, slot, token, captured_at)
  values (p_lecture_code, p_student_id, auth.uid(), p_device_tag, least(4, greatest(0, p_hop)),
          p_slot, lower(p_token), to_timestamp(p_slot * 12))
  on conflict (lecture_code, student_id, slot, token) do nothing;

  return jsonb_build_object('ok', true, 'state', 'queued_waiting_doctor');
end;
$$;

-- Doctor comes back online after broadcasting offline -> sync session & match all waiting proofs!
create or replace function public.sync_offline_session(
  p_subject_id         uuid,
  p_code               text,
  p_secret             text,
  p_started_at         timestamptz,
  p_ended_at           timestamptz,
  p_max_hops           int default 2,
  p_proof_window_hours int default 48
) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_session_id uuid;
  v_row        record;
  v_expected   text;
  v_matched    int := 0;
begin
  if not public.has_subject_access(p_subject_id) then
    raise exception 'forbidden';
  end if;

  insert into public.sessions (owner, subject_id, code, secret, mode, max_hops, proof_window_hours, live_active, rotation_seconds, started_at, ended_at)
  values (auth.uid(), p_subject_id, p_code, p_secret, 'ble', p_max_hops, p_proof_window_hours, false, 12, p_started_at, p_ended_at)
  returning id into v_session_id;

  -- Retroactively verify every waiting proof matching this code + secret + time window
  for v_row in
    select * from public.pending_offline_proofs
    where lecture_code = p_code
      and matched = false
      and hop <= p_max_hops
      and captured_at between (p_started_at - interval '1 minute') and (coalesce(p_ended_at, p_started_at + interval '3 hours') + interval '2 minutes')
      and uploaded_at <= (coalesce(p_ended_at, p_started_at + interval '3 hours') + make_interval(hours => p_proof_window_hours))
  loop
    v_expected := left(encode(hmac(convert_to(p_code || '|' || v_row.slot::text, 'UTF8'),
                                   convert_to(p_secret, 'UTF8'), 'sha256'), 'hex'), 10);
    if v_expected = lower(v_row.token) then
      insert into public.attendance (session_id, student_id, method, device_tag, marked_at, updated_at)
      values (v_session_id, v_row.student_id, 'ble', v_row.device_tag, v_row.captured_at, now())
      on conflict (session_id, student_id) do nothing;

      update public.pending_offline_proofs
      set matched = true, matched_session_id = v_session_id
      where id = v_row.id;

      if v_row.user_id is not null then
        insert into public.notifications (user_id, kind, title, body)
        values (v_row.user_id, 'attendance', 'تم تأكيد حضورك ✓', 'الدكتور راجع المحاضرة وحضورك اتسجل بنجاح.');
      end if;

      v_matched := v_matched + 1;
    end if;
  end loop;

  return jsonb_build_object('ok', true, 'session_id', v_session_id, 'matched_proofs', v_matched);
end;
$$;

-- Storage hygiene: purge old raw proof logs once safely promoted to attendance
create or replace function public.purge_old_proofs(p_days int default 30) returns int
language plpgsql security definer set search_path = public as $$
declare v_cnt int;
begin
  if not public.is_admin() then raise exception 'forbidden'; end if;
  delete from public.live_proofs where uploaded_at < now() - make_interval(days => greatest(7, p_days));
  get diagnostics v_cnt = row_count;
  delete from public.pending_offline_proofs where uploaded_at < now() - make_interval(days => greatest(14, p_days));
  return v_cnt;
end;
$$;

grant execute on function public.submit_proof_anywhere(text, text, bigint, text, int, text) to authenticated;
grant execute on function public.sync_offline_session(uuid, text, text, timestamptz, timestamptz, int, int) to authenticated;
grant execute on function public.purge_old_proofs(int) to authenticated;
