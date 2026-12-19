-- Skema database BINUS @Malang Sports Facility Booking System
-- Target: PostgreSQL 14 atau lebih baru. Belum dijalankan pada server nyata; uji dulu di lingkungan pengembangan.

CREATE TYPE user_role      AS ENUM ('student','lecturer','staff','administrator','facility_manager');
CREATE TYPE facility_type  AS ENUM ('basketball','futsal','volleyball','badminton');
CREATE TYPE slot_status    AS ENUM ('available','booked','closed');
CREATE TYPE booking_status AS ENUM ('confirmed','checked_in','completed','cancelled','expired');
CREATE TYPE report_type    AS ENUM ('daily','monthly');

CREATE TABLE users (
  id              bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  nim             varchar(30)  NOT NULL UNIQUE,      -- NIM (Student) atau nomor induk peran lain
  name            varchar(120) NOT NULL,
  email           varchar(160) NOT NULL,
  password_hash   text         NOT NULL,             -- argon2id, tidak pernah menyimpan password asli
  role            user_role    NOT NULL,
  program         varchar(80),                       -- Student
  nidn            varchar(30),                       -- Lecturer
  department      varchar(80),                       -- Lecturer
  staff_id        varchar(30),                       -- Staff
  unit            varchar(80),                       -- Staff
  is_active       boolean      NOT NULL DEFAULT true,
  failed_attempts int          NOT NULL DEFAULT 0,
  locked_until    timestamptz,
  created_at      timestamptz  NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX users_email_lower ON users (lower(email));

CREATE TABLE facilities (
  id         bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  name       varchar(80)   NOT NULL UNIQUE,
  type       facility_type NOT NULL,
  is_active  boolean       NOT NULL DEFAULT true,
  created_at timestamptz   NOT NULL DEFAULT now()
);

-- Jam operasional. facility_id NULL = semua fasilitas, day_of_week NULL = semua hari (0 = Minggu).
CREATE TABLE schedules (
  id          bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  facility_id bigint REFERENCES facilities(id) ON DELETE CASCADE,
  day_of_week smallint CHECK (day_of_week BETWEEN 0 AND 6),
  open_time   time NOT NULL DEFAULT '06:00',
  close_time  time NOT NULL DEFAULT '19:00',
  CHECK (open_time < close_time)
);
CREATE UNIQUE INDEX schedules_scope ON schedules (COALESCE(facility_id, 0), COALESCE(day_of_week, -1));

CREATE TABLE closures (
  id           bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  facility_id  bigint REFERENCES facilities(id) ON DELETE CASCADE,   -- NULL = semua fasilitas
  closure_date date NOT NULL,
  note         text NOT NULL DEFAULT 'Ditutup',
  created_by   bigint REFERENCES users(id)
);

CREATE TABLE time_slots (
  id          bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  facility_id bigint      NOT NULL REFERENCES facilities(id),
  slot_date   date        NOT NULL,
  start_time  time        NOT NULL,
  end_time    time        NOT NULL,
  status      slot_status NOT NULL DEFAULT 'available',
  UNIQUE (facility_id, slot_date, start_time),
  CHECK (end_time = start_time + interval '1 hour')
);

CREATE TABLE bookings (
  id           bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  user_id      bigint         NOT NULL REFERENCES users(id),
  slot_id      bigint         NOT NULL REFERENCES time_slots(id),
  booking_date date           NOT NULL,                 -- salinan dari slot, dipakai aturan BR-05
  start_time   time           NOT NULL,                 -- salinan dari slot
  status       booking_status NOT NULL DEFAULT 'confirmed',
  created_at   timestamptz    NOT NULL DEFAULT now(),
  check_in_at  timestamptz,
  cancelled_at timestamptz,
  cancelled_by bigint REFERENCES users(id)
);
-- BR-03: satu slot hanya boleh punya satu booking aktif
CREATE UNIQUE INDEX one_active_booking_per_slot
  ON bookings (slot_id) WHERE status IN ('confirmed','checked_in');
-- BR-05: satu pengguna tidak boleh punya dua booking aktif pada jam yang sama
CREATE UNIQUE INDEX one_active_booking_per_user_time
  ON bookings (user_id, booking_date, start_time) WHERE status IN ('confirmed','checked_in');
CREATE INDEX bookings_user_idx ON bookings (user_id, booking_date DESC);

CREATE TABLE notifications (
  id         bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  user_id    bigint  NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  kind       text    NOT NULL,                          -- booking_confirmed, reminder, expired, ...
  message    text    NOT NULL,
  is_read    boolean NOT NULL DEFAULT false,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX notifications_user_idx ON notifications (user_id, is_read, created_at DESC);

CREATE TABLE reports (
  id                 bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  report_type        report_type  NOT NULL,
  period_start       date         NOT NULL,
  period_end         date         NOT NULL,
  total_bookings     int          NOT NULL,
  total_cancellations int         NOT NULL,
  total_expired      int          NOT NULL,
  used_slots         int          NOT NULL,
  total_slots        int          NOT NULL,
  utilization_rate   numeric(5,2) NOT NULL,
  generated_by       bigint       NOT NULL REFERENCES users(id),
  generated_at       timestamptz  NOT NULL DEFAULT now()
);

-- Auditabilitas: setiap reservasi, pembatalan, dan perubahan data mencatat waktu dan pelaku
CREATE TABLE audit_logs (
  id         bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  actor_id   bigint REFERENCES users(id),
  action     text NOT NULL,
  entity     text NOT NULL,
  entity_id  bigint,
  details    jsonb,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE settings (key text PRIMARY KEY, value text NOT NULL);
INSERT INTO settings (key, value) VALUES
  ('grace_period_minutes','15'), ('max_login_attempts','3'),
  ('lock_minutes','15'), ('reminder_minutes','60');

CREATE TABLE sessions (
  id         uuid PRIMARY KEY DEFAULT gen_random_uuid(),   -- PostgreSQL 13+
  user_id    bigint NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  expires_at timestamptz NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);

-- Data awal jam operasional: semua fasilitas, semua hari, 06:00-19:00
INSERT INTO schedules (facility_id, day_of_week, open_time, close_time) VALUES (NULL, NULL, '06:00', '19:00');
-- Akun Administrator pertama dibuat lewat skrip aplikasi (password di-hash), bukan lewat SQL ini.
