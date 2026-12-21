-- Батчевая загрузка данных с параметрами и логированием ошибок (PostgreSQL)
-- Требует, чтобы схема уже была применена (db/ddl.sql).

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
  v_saved_actor TEXT;
  v_user_prefix TEXT;
  v_user_ids BIGINT[];
  v_event_ids BIGINT[];
  v_distance_ids BIGINT[];
  v_new_events BIGINT[] := '{}';
  v_inserted_events BIGINT[];
  v_user_count INT;
  v_distance_count INT;
  v_pair_limit BIGINT;
  v_pair_from BIGINT;
  v_pair_to BIGINT := 0;
  v_bib_base BIGINT;
  v_inserted INT;
  v_regs_inserted INT := 0;
BEGIN
  IF p_batch_size IS NULL OR p_batch_size <= 0 THEN
    RAISE EXCEPTION 'p_batch_size должен быть > 0';
  END IF;
  IF p_users IS NULL OR p_events IS NULL OR p_regs IS NULL OR p_volunteers IS NULL
      OR p_users < 0 OR p_events < 0 OR p_regs < 0 OR p_volunteers < 0 THEN
    RAISE EXCEPTION 'количества строк должны быть целыми неотрицательными числами';
  END IF;
  IF p_seed IS NULL OR p_clear IS NULL THEN
    RAISE EXCEPTION 'p_seed и p_clear не могут быть NULL';
  END IF;

  PERFORM setseed((abs(p_seed::bigint) % 1000000)::double precision / 1000000.0);

  INSERT INTO load_runs(status, started_at, parameters)
  VALUES (
    'running',
    clock_timestamp(),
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

  -- Генератор действует автоматически. Аудит ведётся с changed_by = NULL,
  -- в том числе при создании ролей до появления первого пользователя.
  v_saved_actor := current_setting('app.user_id', true);
  PERFORM set_config('app.user_id', '', true);

  IF p_clear THEN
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
  ELSE
    -- Сохраняем стабильные наборы ID и резервируем номера для этого прогона.
    LOCK TABLE users, roles, user_roles, events, distances, checkpoints,
      registrations, payments, results, checkpoint_results, volunteers
      IN SHARE ROW EXCLUSIVE MODE;
  END IF;

  v_user_prefix := CASE WHEN p_clear THEN 'user' ELSE 'load-' || v_run_id || '-user' END;
  SELECT greatest(coalesce(max(bib_number), 0), 0) INTO v_bib_base FROM registrations;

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
    v_to := LEAST(v_from::bigint + p_batch_size - 1, p_users);
    BEGIN
      INSERT INTO users(email, password_hash, full_name, birth_date, gender, phone, is_active)
      SELECT
        v_user_prefix || lpad(gs::text, greatest(4, length(gs::text)), '0') || '@example.com' AS email,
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
    INSERT INTO user_roles(user_id, role_id)
    SELECT u.id, (SELECT id FROM roles WHERE role_name='runner')
    FROM users u
    WHERE starts_with(u.email, v_user_prefix)
    ON CONFLICT DO NOTHING;

    INSERT INTO user_roles(user_id, role_id)
    SELECT u.id, (SELECT id FROM roles WHERE role_name='organizer')
    FROM users u
    WHERE starts_with(u.email, v_user_prefix) AND u.id % 20 = 0
    ON CONFLICT DO NOTHING;

    INSERT INTO user_roles(user_id, role_id)
    SELECT u.id, (SELECT id FROM roles WHERE role_name='admin')
    FROM users u
    WHERE starts_with(u.email, v_user_prefix) AND u.id <= 10
    ON CONFLICT DO NOTHING;
  EXCEPTION WHEN OTHERS THEN
    PERFORM log_load_error(v_run_id, 'user_roles', NULL, NULL, NULL, SQLSTATE, SQLERRM);
  END;

  v_batch := 0;
  FOR v_from IN 1..p_events BY p_batch_size LOOP
    v_batch := v_batch + 1;
    v_to := LEAST(v_from::bigint + p_batch_size - 1, p_events);
    BEGIN
      WITH organizers AS (
        SELECT array_agg(DISTINCT ur.user_id ORDER BY ur.user_id) AS ids
        FROM user_roles ur
        JOIN roles ro ON ro.id = ur.role_id
        WHERE ro.role_name IN ('admin','organizer')
      ), event_dates AS MATERIALIZED (
        SELECT i, current_date - 30 + (random()*210)::int AS event_date
        FROM generate_series(v_from, v_to) i
      ), inserted_events AS (
        INSERT INTO events(name, event_date, location, description, status, created_by)
        SELECT
          format('City Run %s', ed.i),
          ed.event_date,
          (ARRAY['Москва','Санкт‑Петербург','Казань','Екатеринбург','Новосибирск','Сочи','Нижний Новгород','Самара'])[1 + (random()*7)::int],
          'Массовый забег по городу, семейный формат, электронный хронометраж.',
          CASE
            WHEN ed.event_date > current_date + 60 THEN 'planned'
            WHEN ed.event_date >= current_date THEN 'open'
            WHEN ed.event_date >= current_date - 7 THEN 'closed'
            ELSE 'finished'
          END,
          organizers.ids[1 + floor(random() * cardinality(organizers.ids))::int]
        FROM event_dates ed
        CROSS JOIN organizers
        RETURNING id
      )
      SELECT coalesce(array_agg(id), '{}') INTO v_inserted_events FROM inserted_events;
      v_new_events := v_new_events || v_inserted_events;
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
    CROSS JOIN dist_template t
    WHERE e.id = ANY(v_new_events);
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
    CROSS JOIN marks m
    WHERE d.event_id = ANY(v_new_events);
  EXCEPTION WHEN OTHERS THEN
    PERFORM log_load_error(v_run_id, 'checkpoints', NULL, NULL, NULL, SQLSTATE, SQLERRM);
  END;

  SELECT ARRAY(SELECT id FROM users ORDER BY random(), id) INTO v_user_ids;
  SELECT ARRAY(SELECT id FROM distances ORDER BY random(), id) INTO v_distance_ids;
  SELECT ARRAY(SELECT id FROM events ORDER BY id) INTO v_event_ids;
  v_user_count := cardinality(v_user_ids);
  v_distance_count := cardinality(v_distance_ids);
  v_pair_limit := v_user_count::bigint * v_distance_count;

  -- Перемешиваем списки ID и перебираем пары батчами без повторов.
  -- Новый проход по пользователям сдвигает индекс дистанции на одну позицию.
  v_batch := 0;
  WHILE v_regs_inserted < p_regs AND v_pair_to < v_pair_limit LOOP
    v_batch := v_batch + 1;
    v_pair_from := v_pair_to;
    v_pair_to := least(
      v_pair_from + least(p_batch_size, p_regs - v_regs_inserted),
      v_pair_limit
    );
    BEGIN
      WITH candidate AS (
        SELECT
          gs,
          v_user_ids[1 + (gs % v_user_count)::int] AS user_id,
          v_distance_ids[1 + ((gs % v_user_count + gs / v_user_count) % v_distance_count)::int] AS distance_id
        FROM generate_series(v_pair_from, v_pair_to - 1) gs
      ), joined AS (
        SELECT
          c.user_id,
          c.distance_id,
          d.event_id,
          e.event_date,
          v_bib_base + v_regs_inserted + row_number() OVER (ORDER BY c.gs) AS bib,
          random() AS rnd
        FROM candidate c
        JOIN distances d ON d.id = c.distance_id
        JOIN events e ON e.id = d.event_id
        WHERE NOT EXISTS (
          SELECT 1 FROM registrations r
          WHERE r.user_id = c.user_id AND r.distance_id = c.distance_id
        )
      )
      INSERT INTO registrations(user_id, event_id, distance_id, registration_date, status, bib_number, medical_approved)
      SELECT
        j.user_id,
        j.event_id,
        j.distance_id,
        (j.event_date::timestamptz - make_interval(days => (1 + (random()*60)::int))),
        CASE
          WHEN j.rnd < 0.10 THEN 'pending'
          WHEN j.rnd < 0.15 THEN 'cancelled'
          ELSE 'confirmed'
        END,
        j.bib::int,
        (j.rnd >= 0.15) AND (random() < 0.90)
      FROM joined j;
      GET DIAGNOSTICS v_inserted = ROW_COUNT;
      v_regs_inserted := v_regs_inserted + v_inserted;
    EXCEPTION WHEN OTHERS THEN
      PERFORM log_load_error(v_run_id, 'registrations', v_batch, NULL, NULL, SQLSTATE, SQLERRM);
      EXIT;
    END;
  END LOOP;

  IF v_regs_inserted < p_regs THEN
    PERFORM log_load_error(v_run_id, 'registrations', p_message =>
      format('Запрошено регистраций: %s. Добавлено: %s.', p_regs, v_regs_inserted));
  END IF;

  v_batch := 0;
  FOR v_from IN 1..CEIL(v_regs_inserted::numeric / p_batch_size)::int BY 1 LOOP
    v_batch := v_batch + 1;
    BEGIN
      WITH reg AS (
        SELECT r.id AS registration_id, r.registration_date, d.length_km
        FROM registrations r
        JOIN distances d ON d.id = r.distance_id
        WHERE r.status = 'confirmed' AND r.bib_number > v_bib_base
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
        AND r.bib_number > v_bib_base
        AND e.event_date < current_date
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
    )
    INSERT INTO results(registration_id, finish_time, disqualified)
    SELECT registration_id, finish_time, disq
    FROM with_time;

    -- На дистанции могут уже быть результаты предыдущих прогонов.
    WITH affected_distances AS (
      SELECT DISTINCT r.distance_id
      FROM results res
      JOIN registrations r ON r.id = res.registration_id
      WHERE r.bib_number > v_bib_base
    ), ranked AS (
      SELECT
        res.id,
        dense_rank() OVER (PARTITION BY r.distance_id ORDER BY res.finish_time) AS place_overall,
        dense_rank() OVER (PARTITION BY r.distance_id, u.gender ORDER BY res.finish_time) AS place_gender
      FROM results res
      JOIN registrations r ON r.id = res.registration_id
      JOIN users u ON u.id = r.user_id
      JOIN affected_distances ad ON ad.distance_id = r.distance_id
      WHERE NOT res.disqualified AND res.finish_time IS NOT NULL
    )
    UPDATE results res
    SET place_overall = ranked.place_overall, place_gender = ranked.place_gender
    FROM ranked
    WHERE res.id = ranked.id
      AND (res.place_overall, res.place_gender) IS DISTINCT FROM
          (ranked.place_overall, ranked.place_gender);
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
      WHERE res.disqualified = FALSE AND reg.bib_number > v_bib_base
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
    v_to := LEAST(v_from::bigint + p_batch_size - 1, p_volunteers);
    BEGIN
      INSERT INTO volunteers(full_name, phone, role, event_id, assigned_at)
      SELECT
        format('Volunteer %s', gs) AS full_name,
        '+7' || lpad(((random()*9999999999)::bigint)::text, 10, '0') AS phone,
        (ARRAY['выдача стартовых пакетов','пункт питания','контроль трассы','инфо‑стойка','мед. помощь'])[1 + (random()*4)::int] AS role,
        v_event_ids[1 + floor(random() * cardinality(v_event_ids))::int] AS event_id,
        now() - make_interval(days => (random()*30)::int, secs => (random()*86400)::int) AS assigned_at
      FROM generate_series(v_from, v_to) gs;
    EXCEPTION WHEN OTHERS THEN
      PERFORM log_load_error(v_run_id, 'volunteers', v_batch, v_from, v_to, SQLSTATE, SQLERRM);
    END;
  END LOOP;

  UPDATE load_runs
  SET
    finished_at = clock_timestamp(),
    status = CASE WHEN EXISTS (SELECT 1 FROM load_errors WHERE run_id = v_run_id) THEN 'partial' ELSE 'success' END
  WHERE id = v_run_id;

  PERFORM set_config('app.user_id', coalesce(v_saved_actor, ''), true);
END;
$$;

COMMIT;


