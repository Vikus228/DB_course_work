
BEGIN;


DROP TABLE IF EXISTS checkpoint_results CASCADE;
DROP TABLE IF EXISTS checkpoints CASCADE;
DROP TABLE IF EXISTS results CASCADE;
DROP TABLE IF EXISTS payments CASCADE;
DROP TABLE IF EXISTS registrations CASCADE;
DROP TABLE IF EXISTS distances CASCADE;
DROP TABLE IF EXISTS volunteers CASCADE;
DROP TABLE IF EXISTS events CASCADE;
DROP TABLE IF EXISTS user_roles CASCADE;
DROP TABLE IF EXISTS roles CASCADE;
DROP TABLE IF EXISTS load_errors CASCADE;
DROP TABLE IF EXISTS load_runs CASCADE;
DROP TABLE IF EXISTS audit_log CASCADE;
DROP TABLE IF EXISTS users CASCADE;


CREATE TABLE users (
  id            BIGSERIAL PRIMARY KEY,
  email         TEXT NOT NULL UNIQUE,
  password_hash TEXT NOT NULL,
  full_name     TEXT NOT NULL,
  birth_date    DATE,
  gender        TEXT CHECK (gender IN ('male', 'female', 'other')),
  phone         TEXT,
  created_at    TIMESTAMPTZ NOT NULL DEFAULT now(),
  is_active     BOOLEAN NOT NULL DEFAULT TRUE
);

CREATE INDEX idx_users_created_at ON users(created_at);


CREATE TABLE roles (
  id          BIGSERIAL PRIMARY KEY,
  role_name   TEXT NOT NULL UNIQUE,
  description TEXT,
  created_at  TIMESTAMPTZ NOT NULL DEFAULT now(),
  is_system   BOOLEAN NOT NULL DEFAULT FALSE
);


CREATE TABLE user_roles (
  id          BIGSERIAL PRIMARY KEY,
  user_id     BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE ON UPDATE CASCADE,
  role_id     BIGINT NOT NULL REFERENCES roles(id) ON DELETE RESTRICT ON UPDATE CASCADE,
  assigned_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  assigned_by BIGINT REFERENCES users(id) ON DELETE SET NULL ON UPDATE CASCADE,
  CONSTRAINT uq_user_roles UNIQUE (user_id, role_id)
);

CREATE INDEX idx_user_roles_user_id ON user_roles(user_id);
CREATE INDEX idx_user_roles_role_id ON user_roles(role_id);
CREATE INDEX idx_user_roles_assigned_by ON user_roles(assigned_by);


CREATE TABLE events (
  id          BIGSERIAL PRIMARY KEY,
  name        TEXT NOT NULL,
  event_date  DATE NOT NULL,
  location    TEXT NOT NULL,
  description TEXT,
  status      TEXT NOT NULL CHECK (status IN ('planned', 'open', 'closed', 'finished')),
  created_by  BIGINT REFERENCES users(id) ON DELETE SET NULL ON UPDATE CASCADE,
  created_at  TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX idx_events_event_date ON events(event_date);
CREATE INDEX idx_events_status ON events(status);
CREATE INDEX idx_events_created_by ON events(created_by);


CREATE TABLE distances (
  id               BIGSERIAL PRIMARY KEY,
  event_id         BIGINT NOT NULL REFERENCES events(id) ON DELETE CASCADE ON UPDATE CASCADE,
  name             TEXT NOT NULL,
  length_km        NUMERIC(6,2) NOT NULL CHECK (length_km > 0),
  age_limit        INT NOT NULL DEFAULT 0 CHECK (age_limit >= 0),
  max_participants INT CHECK (max_participants IS NULL OR max_participants > 0),
  start_time       TIME NOT NULL,
  CONSTRAINT uq_distances_event_name UNIQUE (event_id, name),
  CONSTRAINT uq_distances_id_event UNIQUE (id, event_id)
);

CREATE INDEX idx_distances_event_id ON distances(event_id);


CREATE TABLE registrations (
  id                BIGSERIAL PRIMARY KEY,
  user_id           BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE ON UPDATE CASCADE,
  event_id          BIGINT NOT NULL REFERENCES events(id) ON DELETE CASCADE ON UPDATE CASCADE,
  distance_id       BIGINT NOT NULL REFERENCES distances(id) ON DELETE CASCADE ON UPDATE CASCADE,
  registration_date TIMESTAMPTZ NOT NULL DEFAULT now(),
  status            TEXT NOT NULL CHECK (status IN ('pending', 'confirmed', 'cancelled')),
  bib_number        INT NOT NULL UNIQUE,
  medical_approved  BOOLEAN NOT NULL DEFAULT FALSE,
  CONSTRAINT uq_reg_user_distance UNIQUE (user_id, distance_id),
  CONSTRAINT fk_reg_distance_event FOREIGN KEY (distance_id, event_id)
    REFERENCES distances(id, event_id) ON DELETE CASCADE ON UPDATE CASCADE
);

CREATE INDEX idx_registrations_user_id ON registrations(user_id);
CREATE INDEX idx_registrations_event_id ON registrations(event_id);
CREATE INDEX idx_registrations_distance_id ON registrations(distance_id);
CREATE INDEX idx_registrations_status ON registrations(status);
CREATE INDEX idx_registrations_registration_date ON registrations(registration_date);
CREATE INDEX idx_registrations_event_distance_status ON registrations(event_id, distance_id, status);


CREATE TABLE payments (
  id              BIGSERIAL PRIMARY KEY,
  registration_id BIGINT NOT NULL REFERENCES registrations(id) ON DELETE CASCADE ON UPDATE CASCADE,
  amount          NUMERIC(10,2) NOT NULL CHECK (amount >= 0),
  payment_date    TIMESTAMPTZ NOT NULL DEFAULT now(),
  payment_method  TEXT NOT NULL,
  payment_status  TEXT NOT NULL CHECK (payment_status IN ('paid', 'failed', 'refunded')),
  transaction_id  TEXT NOT NULL,
  CONSTRAINT uq_payments_registration UNIQUE (registration_id)
);

CREATE INDEX idx_payments_registration_id ON payments(registration_id);
CREATE INDEX idx_payments_payment_date ON payments(payment_date);
CREATE INDEX idx_payments_payment_status ON payments(payment_status);
CREATE INDEX idx_payments_status_date ON payments(payment_status, payment_date);
CREATE INDEX idx_payments_payment_method ON payments(payment_method);


CREATE TABLE results (
  id              BIGSERIAL PRIMARY KEY,
  registration_id BIGINT NOT NULL REFERENCES registrations(id) ON DELETE CASCADE ON UPDATE CASCADE,
  finish_time     INTERVAL,
  place_overall   INT CHECK (place_overall IS NULL OR place_overall > 0),
  place_gender    INT CHECK (place_gender IS NULL OR place_gender > 0),
  disqualified    BOOLEAN NOT NULL DEFAULT FALSE,
  recorded_at     TIMESTAMPTZ NOT NULL DEFAULT now(),
  CONSTRAINT uq_results_registration UNIQUE (registration_id)
);

CREATE INDEX idx_results_registration_id ON results(registration_id);
CREATE INDEX idx_results_recorded_at ON results(recorded_at);
CREATE INDEX idx_results_place_overall ON results(place_overall);
CREATE INDEX idx_results_finish_time ON results(finish_time);
CREATE INDEX idx_results_disqualified ON results(disqualified);


CREATE TABLE checkpoints (
  id           BIGSERIAL PRIMARY KEY,
  distance_id  BIGINT NOT NULL REFERENCES distances(id) ON DELETE CASCADE ON UPDATE CASCADE,
  name         TEXT NOT NULL,
  km_mark      NUMERIC(6,2) NOT NULL CHECK (km_mark >= 0),
  time_limit   INTERVAL,
  order_number INT NOT NULL CHECK (order_number > 0),
  CONSTRAINT uq_checkpoints_distance_order UNIQUE (distance_id, order_number)
);

CREATE INDEX idx_checkpoints_distance_id ON checkpoints(distance_id);


CREATE TABLE checkpoint_results (
  id              BIGSERIAL PRIMARY KEY,
  checkpoint_id   BIGINT NOT NULL REFERENCES checkpoints(id) ON DELETE CASCADE ON UPDATE CASCADE,
  registration_id BIGINT NOT NULL REFERENCES registrations(id) ON DELETE CASCADE ON UPDATE CASCADE,
  pass_time       INTERVAL,
  created_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
  is_valid        BOOLEAN NOT NULL DEFAULT TRUE,
  CONSTRAINT uq_checkpoint_results UNIQUE (checkpoint_id, registration_id)
);

CREATE INDEX idx_checkpoint_results_checkpoint_id ON checkpoint_results(checkpoint_id);
CREATE INDEX idx_checkpoint_results_registration_id ON checkpoint_results(registration_id);


CREATE TABLE volunteers (
  id          BIGSERIAL PRIMARY KEY,
  full_name   TEXT NOT NULL,
  phone       TEXT,
  role        TEXT NOT NULL,
  event_id    BIGINT REFERENCES events(id) ON DELETE SET NULL ON UPDATE CASCADE,
  assigned_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX idx_volunteers_event_id ON volunteers(event_id);


CREATE TABLE audit_log (
  id         BIGSERIAL PRIMARY KEY,
  table_name TEXT NOT NULL,
  operation  TEXT NOT NULL CHECK (operation IN ('INSERT', 'UPDATE', 'DELETE')),
  record_id  BIGINT,
  old_data   JSONB,
  new_data   JSONB,
  changed_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  changed_by BIGINT REFERENCES users(id) ON DELETE SET NULL ON UPDATE CASCADE
);

CREATE INDEX idx_audit_log_table_name ON audit_log(table_name);
CREATE INDEX idx_audit_log_changed_at ON audit_log(changed_at);
CREATE INDEX idx_audit_log_changed_by ON audit_log(changed_by);


CREATE TABLE load_runs (
  id          BIGSERIAL PRIMARY KEY,
  started_at  TIMESTAMPTZ NOT NULL DEFAULT now(),
  finished_at TIMESTAMPTZ,
  status      TEXT NOT NULL CHECK (status IN ('running', 'success', 'partial', 'failed')),
  parameters  JSONB NOT NULL DEFAULT '{}'::jsonb,
  note        TEXT
);

CREATE INDEX idx_load_runs_started_at ON load_runs(started_at);

CREATE TABLE load_errors (
  id         BIGSERIAL PRIMARY KEY,
  run_id     BIGINT NOT NULL REFERENCES load_runs(id) ON DELETE CASCADE ON UPDATE CASCADE,
  stage      TEXT NOT NULL,
  batch_no   INT,
  batch_from INT,
  batch_to   INT,
  sqlstate   TEXT,
  message    TEXT,
  detail     TEXT,
  hint       TEXT,
  context    TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX idx_load_errors_run_id ON load_errors(run_id);
CREATE INDEX idx_load_errors_created_at ON load_errors(created_at);


CREATE OR REPLACE FUNCTION audit_log_row() RETURNS TRIGGER AS $$
DECLARE
  v_user_id BIGINT;
  v_record_id BIGINT;
BEGIN
  BEGIN
    v_user_id := NULLIF(current_setting('app.user_id', true), '')::BIGINT;
  EXCEPTION WHEN OTHERS THEN
    v_user_id := NULL;
  END;

  IF (TG_OP = 'DELETE') THEN
    v_record_id := COALESCE((OLD).id, NULL);
    INSERT INTO audit_log(table_name, operation, record_id, old_data, new_data, changed_by)
    VALUES (TG_TABLE_NAME, TG_OP, v_record_id, to_jsonb(OLD), NULL, v_user_id);
    RETURN OLD;
  ELSIF (TG_OP = 'UPDATE') THEN
    v_record_id := COALESCE((NEW).id, (OLD).id, NULL);
    INSERT INTO audit_log(table_name, operation, record_id, old_data, new_data, changed_by)
    VALUES (TG_TABLE_NAME, TG_OP, v_record_id, to_jsonb(OLD), to_jsonb(NEW), v_user_id);
    RETURN NEW;
  ELSE
    v_record_id := COALESCE((NEW).id, NULL);
    INSERT INTO audit_log(table_name, operation, record_id, old_data, new_data, changed_by)
    VALUES (TG_TABLE_NAME, TG_OP, v_record_id, NULL, to_jsonb(NEW), v_user_id);
    RETURN NEW;
  END IF;
END;
$$ LANGUAGE plpgsql;

DO $$
DECLARE
  t TEXT;
BEGIN
  FOREACH t IN ARRAY ARRAY[
    'users',
    'roles',
    'user_roles',
    'events',
    'distances',
    'registrations',
    'payments',
    'results',
    'checkpoints',
    'checkpoint_results',
    'volunteers'
  ]
  LOOP
    EXECUTE format('DROP TRIGGER IF EXISTS tr_audit_%I ON %I', t, t);
    EXECUTE format(
      'CREATE TRIGGER tr_audit_%I AFTER INSERT OR UPDATE OR DELETE ON %I FOR EACH ROW EXECUTE FUNCTION audit_log_row()',
      t, t
    );
  END LOOP;
END
$$;


CREATE OR REPLACE VIEW vw_participants_results AS
SELECT
  r.id          AS registration_id,
  r.status      AS registration_status,
  r.bib_number,
  r.medical_approved,
  r.registration_date,

  u.id          AS user_id,
  u.full_name,
  u.gender,
  u.birth_date,
  u.email,
  u.phone,
  u.is_active,

  e.id          AS event_id,
  e.name        AS event_name,
  e.event_date,
  e.location,
  e.status      AS event_status,

  d.id          AS distance_id,
  d.name        AS distance_name,
  d.length_km,
  d.start_time,

  res.finish_time,
  res.place_overall,
  res.place_gender,
  res.disqualified,
  res.recorded_at,

  p.amount      AS payment_amount,
  p.payment_date,
  p.payment_method,
  p.payment_status,
  p.transaction_id
FROM registrations r
JOIN users u        ON u.id = r.user_id
JOIN events e       ON e.id = r.event_id
JOIN distances d    ON d.id = r.distance_id
LEFT JOIN results res   ON res.registration_id = r.id
LEFT JOIN payments p    ON p.registration_id = r.id;

CREATE OR REPLACE VIEW vw_distance_statistics AS
WITH base AS (
  SELECT
    r.event_id,
    r.distance_id,
    r.status AS registration_status,
    p.payment_status,
    res.finish_time,
    res.disqualified
  FROM registrations r
  LEFT JOIN payments p ON p.registration_id = r.id
  LEFT JOIN results res ON res.registration_id = r.id
)
SELECT
  e.id AS event_id,
  e.name AS event_name,
  e.event_date,
  e.location,
  e.status AS event_status,
  d.id AS distance_id,
  d.name AS distance_name,
  d.length_km,
  d.age_limit,
  d.max_participants,
  d.start_time,

  count(*) AS registrations_total,
  count(*) FILTER (WHERE b.registration_status='confirmed') AS registrations_confirmed,
  count(*) FILTER (WHERE b.registration_status='pending')   AS registrations_pending,
  count(*) FILTER (WHERE b.registration_status='cancelled') AS registrations_cancelled,

  count(*) FILTER (WHERE b.payment_status='paid')     AS payments_paid_cnt,
  count(*) FILTER (WHERE b.payment_status='failed')   AS payments_failed_cnt,
  count(*) FILTER (WHERE b.payment_status='refunded') AS payments_refunded_cnt,

  count(*) FILTER (WHERE b.disqualified=false AND b.finish_time IS NOT NULL) AS finishers_cnt,
  count(*) FILTER (WHERE b.disqualified=true) AS disqualified_cnt,

  make_interval(secs => round(avg(extract(epoch FROM b.finish_time))
    FILTER (WHERE b.disqualified=false AND b.finish_time IS NOT NULL))::int
  ) AS avg_finish_time,
  min(b.finish_time) FILTER (WHERE b.disqualified=false AND b.finish_time IS NOT NULL) AS min_finish_time,
  max(b.finish_time) FILTER (WHERE b.disqualified=false AND b.finish_time IS NOT NULL) AS max_finish_time
FROM base b
JOIN events e    ON e.id = b.event_id
JOIN distances d ON d.id = b.distance_id
GROUP BY
  e.id, e.name, e.event_date, e.location, e.status,
  d.id, d.name, d.length_km, d.age_limit, d.max_participants, d.start_time;

CREATE OR REPLACE VIEW vw_financial_report AS
SELECT
  e.id AS event_id,
  e.name AS event_name,
  e.event_date,
  e.location,
  d.id AS distance_id,
  d.name AS distance_name,
  d.length_km,

  count(*) AS registrations_total,
  count(*) FILTER (WHERE r.status='confirmed') AS registrations_confirmed,

  count(p.id) AS payments_total,
  count(p.id) FILTER (WHERE p.payment_status='paid')     AS payments_paid_cnt,
  count(p.id) FILTER (WHERE p.payment_status='failed')   AS payments_failed_cnt,
  count(p.id) FILTER (WHERE p.payment_status='refunded') AS payments_refunded_cnt,

  coalesce(sum(p.amount) FILTER (WHERE p.payment_status='paid'), 0)     AS amount_paid,
  coalesce(sum(p.amount) FILTER (WHERE p.payment_status='refunded'), 0) AS amount_refunded,
  coalesce(sum(p.amount), 0) AS amount_all_statuses,

  coalesce(
    sum(CASE
      WHEN p.payment_status='paid' THEN p.amount
      WHEN p.payment_status='refunded' THEN -p.amount
      ELSE 0
    END),
  0) AS net_revenue
FROM registrations r
JOIN events e    ON e.id = r.event_id
JOIN distances d ON d.id = r.distance_id
LEFT JOIN payments p ON p.registration_id = r.id
GROUP BY
  e.id, e.name, e.event_date, e.location,
  d.id, d.name, d.length_km;

COMMIT;


