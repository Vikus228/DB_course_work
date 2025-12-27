-- Батчевая загрузка данных с параметрами и логированием ошибок (PostgreSQL)
-- Требует, чтобы схема уже была применена (db/schema.sql).

BEGIN;

-- Логирование текущего исключения (вызывать из EXCEPTION-блока)
CREATE OR REPLACE FUNCTION log_load_error(
  p_run_id BIGINT,
  p_stage TEXT,
  p_batch_no INT DEFAULT NULL,
  p_batch_from INT DEFAULT NULL,
  p_batch_to INT DEFAULT NULL,
  p_sqlstate TEXT DEFAULT NULL,
  p_message  TEXT DEFAULT NULL,
  p_detail   TEXT DEFAULT NULL,
  p_hint     TEXT DEFAULT NULL,
  p_context  TEXT DEFAULT NULL
) RETURNS VOID AS $$
BEGIN
  INSERT INTO load_errors(run_id, stage, batch_no, batch_from, batch_to, sqlstate, message, detail, hint, context)
  VALUES (p_run_id, p_stage, p_batch_no, p_batch_from, p_batch_to, p_sqlstate, p_message, p_detail, p_hint, p_context);
END;
$$ LANGUAGE plpgsql;

-- Главная процедура батч-загрузки
CREATE OR REPLACE PROCEDURE batch_load(
  p_users       INT DEFAULT 1000,
  p_events      INT DEFAULT 200,
  p_regs        INT DEFAULT 7000,
  p_volunteers  INT DEFAULT 700,
  p_batch_size  INT DEFAULT 1000,
  p_seed        INT DEFAULT 42,
  p_clear       BOOLEAN DEFAULT TRUE
)
LANGUAGE plpgsql
AS $$
DECLARE
  v_run_id BIGINT;
  v_batch  INT;
  v_from   INT;
  v_to     INT;
  v_seed   DOUBLE PRECISION;
BEGIN
  IF p_batch_size IS NULL OR p_batch_size <= 0 THEN
    RAISE EXCEPTION 'p_batch_size должен быть > 0';
  END IF;
  IF p_users < 0 OR p_events < 0 OR p_regs < 0 OR p_volunteers < 0 THEN
    RAISE EXCEPTION 'количества строк не могут быть отрицательными';
  END IF;

  v_seed := ((abs(p_seed) % 1000000)::double precision / 1000000.0);
  PERFORM setseed(v_seed);

  INSERT INTO load_runs(status, parameters)
  VALUES (
    'running',
    jsonb_build_object(
      'users', p_users,
      'events', p_events,
      'registrations', p_regs,
      'volunteers', p_volunteers,
      'batch_size', p_batch_size,
      'seed', p_seed,
      'clear', p_clear
    )
  )
  RETURNING id INTO v_run_id;

  BEGIN
    PERFORM set_config('app.user_id', '1', false);
  EXCEPTION WHEN OTHERS THEN
    NULL;
  END;

  IF p_clear THEN
    BEGIN
      TRUNCATE TABLE
        checkpoint_results,
        checkpoints,
        results,
        payments,
        registrations,
        distances,
        volunteers,
        events,
        user_roles,
        roles,
        audit_log,
        users
      RESTART IDENTITY CASCADE;
    EXCEPTION WHEN OTHERS THEN
      PERFORM log_load_error(v_run_id, 'truncate', NULL, NULL, NULL, SQLSTATE, SQLERRM);
      RAISE;
    END;
  END IF;

  BEGIN
    INSERT INTO roles(role_name, description, is_system)
    VALUES
      ('admin', 'Администратор системы', TRUE),
      ('organizer', 'Организатор мероприятий', TRUE),
      ('runner', 'Участник (бегун)', TRUE)
    ON CONFLICT (role_name) DO NOTHING;
  EXCEPTION WHEN OTHERS THEN
    PERFORM log_load_error(v_run_id, 'roles', NULL, NULL, NULL, SQLSTATE, SQLERRM);
  END;

  v_batch := 0;
  FOR v_from IN 1..p_users BY p_batch_size LOOP
    v_batch := v_batch + 1;
    v_to := LEAST(v_from + p_batch_size - 1, p_users);
    BEGIN
      INSERT INTO users(email, password_hash, full_name, birth_date, gender, phone, is_active)
      SELECT
        format('user%04s@example.com', gs) AS email,
        md5(random()::text)               AS password_hash,
        format('User %s', gs)             AS full_name,
        (date '1960-01-01' + ((random() * 18250)::int))::date AS birth_date,
        (ARRAY['male','female','other'])[1 + (random()*2)::int] AS gender,
        '+7' || lpad(((random()*9999999999)::bigint)::text, 10, '0') AS phone,
        (random() > 0.03) AS is_active
      FROM generate_series(v_from, v_to) gs;
    EXCEPTION WHEN OTHERS THEN
      PERFORM log_load_error(v_run_id, 'users', v_batch, v_from, v_to, SQLSTATE, SQLERRM);
    END;
  END LOOP;

  BEGIN
    INSERT INTO user_roles(user_id, role_id, assigned_by)
    SELECT u.id, (SELECT id FROM roles WHERE role_name='runner'), 1
    FROM users u
    ON CONFLICT DO NOTHING;

    INSERT INTO user_roles(user_id, role_id, assigned_by)
    SELECT u.id, (SELECT id FROM roles WHERE role_name='organizer'), 1
    FROM users u
    WHERE (u.id % 20 = 0)
    ON CONFLICT DO NOTHING;

    INSERT INTO user_roles(user_id, role_id, assigned_by)
    SELECT u.id, (SELECT id FROM roles WHERE role_name='admin'), 1
    FROM users u
    WHERE u.id <= 10
    ON CONFLICT DO NOTHING;
  EXCEPTION WHEN OTHERS THEN
    PERFORM log_load_error(v_run_id, 'user_roles', NULL, NULL, NULL, SQLSTATE, SQLERRM);
  END;

  v_batch := 0;
  FOR v_from IN 1..p_events BY p_batch_size LOOP
    v_batch := v_batch + 1;
    v_to := LEAST(v_from + p_batch_size - 1, p_events);
    BEGIN
      WITH organizers AS (
        SELECT DISTINCT ur.user_id
        FROM user_roles ur
        JOIN roles ro ON ro.id = ur.role_id
        WHERE ro.role_name IN ('admin','organizer')
      )
      INSERT INTO events(name, event_date, location, description, status, created_by)
      SELECT
        format('City Run %s', i),
        (current_date - 30 + (random()*210)::int)::date AS event_date,
        (ARRAY['Москва','Санкт‑Петербург','Казань','Екатеринбург','Новосибирск','Сочи','Нижний Новгород','Самара'])[1 + (random()*7)::int] AS location,
        'Массовый забег по городу, семейный формат, электронный хронометраж.' AS description,
        CASE
          WHEN (current_date - 30 + (random()*210)::int)::date > current_date + 60 THEN 'planned'
          WHEN (current_date - 30 + (random()*210)::int)::date >= current_date THEN 'open'
          WHEN (current_date - 30 + (random()*210)::int)::date >= current_date - 7 THEN 'closed'
          ELSE 'finished'
        END AS status,
        (SELECT user_id FROM organizers ORDER BY random() LIMIT 1) AS created_by
      FROM generate_series(v_from, v_to) i;
    EXCEPTION WHEN OTHERS THEN
      PERFORM log_load_error(v_run_id, 'events', v_batch, v_from, v_to, SQLSTATE, SQLERRM);
    END;
  END LOOP;

  BEGIN
    WITH dist_template AS (
      SELECT * FROM (VALUES
        ('5 км', 5.00::numeric, 12, 1500, '09:00'::time),
        ('10 км', 10.00::numeric, 14, 2000, '09:30'::time),
        ('Полумарафон', 21.10::numeric, 16, 3000, '10:00'::time),
        ('Марафон', 42.20::numeric, 18, 5000, '10:30'::time)
      ) AS t(name, length_km, age_limit, max_participants, start_time)
    )
    INSERT INTO distances(event_id, name, length_km, age_limit, max_participants, start_time)
    SELECT e.id, t.name, t.length_km, t.age_limit, t.max_participants, t.start_time
    FROM events e
    CROSS JOIN dist_template t;
  EXCEPTION WHEN OTHERS THEN
    PERFORM log_load_error(v_run_id, 'distances', NULL, NULL, NULL, SQLSTATE, SQLERRM);
  END;

  BEGIN
    WITH marks AS (
      SELECT * FROM (VALUES
        (1, 0.25::numeric, '25%'),
        (2, 0.50::numeric, '50%'),
        (3, 0.75::numeric, '75%'),
        (4, 1.00::numeric, 'Финиш')
      ) AS m(order_number, frac, label)
    )
    INSERT INTO checkpoints(distance_id, name, km_mark, time_limit, order_number)
    SELECT
      d.id,
      format('КП %s', m.label) AS name,
      round(d.length_km * m.frac, 2) AS km_mark,
      make_interval(secs => GREATEST(0, (round(d.length_km * m.frac * 600))::int)) AS time_limit,
      m.order_number
    FROM distances d
    CROSS JOIN marks m;
  EXCEPTION WHEN OTHERS THEN
    PERFORM log_load_error(v_run_id, 'checkpoints', NULL, NULL, NULL, SQLSTATE, SQLERRM);
  END;

  v_batch := 0;
  FOR v_from IN 1..p_regs BY p_batch_size LOOP
    v_batch := v_batch + 1;
    v_to := LEAST(v_from + p_batch_size - 1, p_regs);
    BEGIN
      WITH candidate AS (
        SELECT
          gs AS bib,
          (1 + floor(random() * GREATEST(1, p_users)))::bigint AS user_id,
          (SELECT id FROM distances ORDER BY random() LIMIT 1) AS distance_id
        FROM generate_series(v_from, v_to) gs
      ),
      dedup AS (
        SELECT DISTINCT ON (user_id, distance_id) bib, user_id, distance_id
        FROM candidate
        ORDER BY user_id, distance_id, bib
      ),
      joined AS (
        SELECT
          d.bib,
          d.user_id,
          d.distance_id,
          ds.event_id,
          e.event_date,
          random() AS rnd
        FROM dedup d
        JOIN distances ds ON ds.id = d.distance_id
        JOIN events e ON e.id = ds.event_id
      )
      INSERT INTO registrations(user_id, event_id, distance_id, registration_date, status, bib_number, medical_approved)
      SELECT
        j.user_id,
        j.event_id,
        j.distance_id,
        (j.event_date::timestamptz - make_interval(days => (1 + (random()*60)::int))) AS registration_date,
        CASE
          WHEN j.rnd < 0.10 THEN 'pending'
          WHEN j.rnd < 0.15 THEN 'cancelled'
          ELSE 'confirmed'
        END AS status,
        j.bib::int AS bib_number,
        (j.rnd >= 0.15) AND (random() < 0.90) AS medical_approved
      FROM joined j
      ON CONFLICT DO NOTHING;
    EXCEPTION WHEN OTHERS THEN
      PERFORM log_load_error(v_run_id, 'registrations', v_batch, v_from, v_to, SQLSTATE, SQLERRM);
    END;
  END LOOP;

  v_batch := 0;
  FOR v_from IN 1..CEIL(p_regs::numeric / p_batch_size)::int BY 1 LOOP
    v_batch := v_batch + 1;
    BEGIN
      WITH reg AS (
        SELECT r.id AS registration_id, r.registration_date, d.length_km
        FROM registrations r
        JOIN distances d ON d.id = r.distance_id
        WHERE r.status = 'confirmed'
        ORDER BY r.id
        OFFSET (v_batch - 1) * p_batch_size
        LIMIT p_batch_size
      ),
      picked AS (
        SELECT *
        FROM reg
        WHERE random() < 0.93
      ),
      amounts AS (
        SELECT
          registration_id,
          registration_date,
          CASE
            WHEN length_km <= 5.5 THEN 500.00
            WHEN length_km <= 10.5 THEN 800.00
            WHEN length_km <= 22.0 THEN 1200.00
            ELSE 1500.00
          END::numeric(10,2) AS amount
        FROM picked
      )
      INSERT INTO payments(registration_id, amount, payment_date, payment_method, payment_status, transaction_id)
      SELECT
        a.registration_id,
        a.amount,
        a.registration_date + make_interval(days => (1 + (random()*10)::int), secs => (random()*86400)::int) AS payment_date,
        (ARRAY['card','sbp','cash','bank_transfer'])[1 + (random()*3)::int] AS payment_method,
        CASE
          WHEN random() < 0.90 THEN 'paid'
          WHEN random() < 0.97 THEN 'failed'
          ELSE 'refunded'
        END AS payment_status,
        'TX-' || a.registration_id::text || '-' || substr(md5(random()::text), 1, 10) AS transaction_id
      FROM amounts a
      ON CONFLICT DO NOTHING;
    EXCEPTION WHEN OTHERS THEN
      PERFORM log_load_error(v_run_id, 'payments', v_batch, NULL, NULL, SQLSTATE, SQLERRM);
    END;
  END LOOP;

  BEGIN
    WITH paid_regs AS (
      SELECT
        r.id AS registration_id,
        r.user_id,
        r.distance_id,
        d.event_id,
        d.length_km,
        e.event_date
      FROM registrations r
      JOIN distances d ON d.id = r.distance_id
      JOIN events e ON e.id = d.event_id
      JOIN payments p ON p.registration_id = r.id AND p.payment_status = 'paid'
      WHERE r.status = 'confirmed'
    ),
    base AS (
      SELECT
        pr.*,
        (240 + random()*240) AS pace_sec,
        (random() < 0.01) AS disq
      FROM paid_regs pr
      WHERE random() < 0.95
    ),
    with_time AS (
      SELECT
        registration_id,
        user_id,
        distance_id,
        event_id,
        disq,
        make_interval(secs => GREATEST(1, round(length_km * pace_sec)::int)) AS finish_time
      FROM base
    ),
    ranked AS (
      SELECT
        wt.*,
        u.gender,
        CASE WHEN disq THEN NULL
             ELSE dense_rank() OVER (PARTITION BY event_id, distance_id ORDER BY extract(epoch FROM finish_time))
        END AS place_overall,
        CASE WHEN disq THEN NULL
             ELSE dense_rank() OVER (PARTITION BY event_id, distance_id, u.gender ORDER BY extract(epoch FROM finish_time))
        END AS place_gender
      FROM with_time wt
      JOIN users u ON u.id = wt.user_id
    )
    INSERT INTO results(registration_id, finish_time, place_overall, place_gender, disqualified)
    SELECT registration_id, finish_time, place_overall, place_gender, disq
    FROM ranked
    ON CONFLICT (registration_id) DO NOTHING;
  EXCEPTION WHEN OTHERS THEN
    PERFORM log_load_error(v_run_id, 'results', NULL, NULL, NULL, SQLSTATE, SQLERRM);
  END;

  BEGIN
    WITH fin AS (
      SELECT
        res.registration_id,
        res.finish_time,
        reg.distance_id,
        d.length_km
      FROM results res
      JOIN registrations reg ON reg.id = res.registration_id
      JOIN distances d ON d.id = reg.distance_id
      WHERE res.disqualified = FALSE
    ),
    cp AS (
      SELECT c.id AS checkpoint_id, c.distance_id, c.km_mark
      FROM checkpoints c
    ),
    joined AS (
      SELECT
        f.registration_id,
        c.checkpoint_id,
        c.km_mark,
        f.length_km,
        extract(epoch FROM f.finish_time) AS finish_sec
      FROM fin f
      JOIN cp c ON c.distance_id = f.distance_id
    ),
    calc AS (
      SELECT
        checkpoint_id,
        registration_id,
        make_interval(secs => GREATEST(0,
          round((finish_sec * (km_mark / NULLIF(length_km, 0))) + (random()*60 - 30))::int
        )) AS pass_time
      FROM joined
    )
    INSERT INTO checkpoint_results(checkpoint_id, registration_id, pass_time, is_valid)
    SELECT checkpoint_id, registration_id, pass_time, (random() > 0.01) AS is_valid
    FROM calc
    ON CONFLICT DO NOTHING;
  EXCEPTION WHEN OTHERS THEN
    PERFORM log_load_error(v_run_id, 'checkpoint_results', NULL, NULL, NULL, SQLSTATE, SQLERRM);
  END;

  v_batch := 0;
  FOR v_from IN 1..p_volunteers BY p_batch_size LOOP
    v_batch := v_batch + 1;
    v_to := LEAST(v_from + p_batch_size - 1, p_volunteers);
    BEGIN
      INSERT INTO volunteers(full_name, phone, role, event_id, assigned_at)
      SELECT
        format('Volunteer %s', gs) AS full_name,
        '+7' || lpad(((random()*9999999999)::bigint)::text, 10, '0') AS phone,
        (ARRAY['выдача стартовых пакетов','пункт питания','контроль трассы','инфо‑стойка','мед. помощь'])[1 + (random()*4)::int] AS role,
        (SELECT id FROM events ORDER BY random() LIMIT 1) AS event_id,
        now() - make_interval(days => (random()*30)::int, secs => (random()*86400)::int) AS assigned_at
      FROM generate_series(v_from, v_to) gs;
    EXCEPTION WHEN OTHERS THEN
      PERFORM log_load_error(v_run_id, 'volunteers', v_batch, v_from, v_to, SQLSTATE, SQLERRM);
    END;
  END LOOP;

  UPDATE load_runs
  SET
    finished_at = now(),
    status = CASE WHEN EXISTS (SELECT 1 FROM load_errors WHERE run_id = v_run_id) THEN 'partial' ELSE 'success' END
  WHERE id = v_run_id;

EXCEPTION WHEN OTHERS THEN
  IF v_run_id IS NOT NULL THEN
    PERFORM log_load_error(v_run_id, 'fatal', NULL, NULL, NULL, SQLSTATE, SQLERRM);
    UPDATE load_runs SET finished_at = now(), status = 'failed' WHERE id = v_run_id;
  END IF;
  RAISE;
END;
$$;

COMMIT;


