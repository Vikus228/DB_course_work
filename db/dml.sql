BEGIN;

INSERT INTO roles(role_name, description, is_system)
VALUES
  ('admin', 'Администратор системы', TRUE),
  ('organizer', 'Организатор мероприятий', TRUE),
  ('runner', 'Участник (бегун)', TRUE)
ON CONFLICT (role_name) DO NOTHING;


INSERT INTO users(email, password_hash, full_name, birth_date, gender, phone, is_active)
SELECT
  'user' || lpad(gs::text, 4, '0') || '@example.com' AS email,
  md5(random()::text)               AS password_hash,
  format('User %s', gs)             AS full_name,
  (date '1960-01-01' + ((random() * 18250)::int))::date AS birth_date, -- up to ~2010
  (ARRAY['male','female','other'])[1 + (random()*2)::int] AS gender,
  '+7' || lpad(((random()*9999999999)::bigint)::text, 10, '0') AS phone,
  (random() > 0.03) AS is_active
FROM generate_series(1, 1000) gs;

SELECT set_config('app.user_id', '1', false);

WITH r AS (
  SELECT
    (SELECT id FROM roles WHERE role_name='runner')     AS runner_id,
    (SELECT id FROM roles WHERE role_name='organizer')  AS organizer_id,
    (SELECT id FROM roles WHERE role_name='admin')      AS admin_id
)
INSERT INTO user_roles(user_id, role_id, assigned_by)
SELECT u.id, r.runner_id, 1
FROM users u CROSS JOIN r
ON CONFLICT DO NOTHING;

WITH r AS (
  SELECT (SELECT id FROM roles WHERE role_name='organizer') AS organizer_id
)
INSERT INTO user_roles(user_id, role_id, assigned_by)
SELECT u.id, r.organizer_id, 1
FROM users u CROSS JOIN r
WHERE (u.id % 20 = 0) -- 5%
ON CONFLICT DO NOTHING;

WITH r AS (
  SELECT (SELECT id FROM roles WHERE role_name='admin') AS admin_id
)
INSERT INTO user_roles(user_id, role_id, assigned_by)
SELECT u.id, r.admin_id, 1
FROM users u CROSS JOIN r
WHERE u.id <= 10
ON CONFLICT DO NOTHING;


WITH organizers AS (
  SELECT array_agg(DISTINCT ur.user_id ORDER BY ur.user_id) AS ids
  FROM user_roles ur
  JOIN roles ro ON ro.id = ur.role_id
  WHERE ro.role_name IN ('admin','organizer')
),
base AS (
  SELECT
    gs AS i,
    (current_date - 30 + (random()*210)::int)::date AS event_date,
    organizers.ids[1 + floor(random() * cardinality(organizers.ids))::int] AS created_by
  FROM generate_series(1, 200) gs
  CROSS JOIN organizers
)
INSERT INTO events(name, event_date, location, description, status, created_by)
SELECT
  format('City Run %s', i),
  event_date,
  (ARRAY['Москва','Санкт‑Петербург','Казань','Екатеринбург','Новосибирск','Сочи','Нижний Новгород','Самара'])[1 + (random()*7)::int] AS location,
  'Массовый забег по городу, семейный формат, электронный хронометраж.' AS description,
  CASE
    WHEN event_date > current_date + 60 THEN 'planned'
    WHEN event_date >= current_date THEN 'open'
    WHEN event_date >= current_date - 7 THEN 'closed'
    ELSE 'finished'
  END AS status,
  created_by
FROM base;

WITH dist_template AS (
  SELECT * FROM (VALUES
    ('5 км', 5.00::numeric, 12, 1500, '09:00'::time),
    ('10 км', 10.00::numeric, 14, 2000, '09:30'::time),
    ('Полумарафон', 21.10::numeric, 16, 3000, '10:00'::time),
    ('Марафон', 42.20::numeric, 18, 5000, '10:30'::time)
  ) AS t(name, length_km, age_limit, max_participants, start_time)
)
INSERT INTO distances(event_id, name, length_km, age_limit, max_participants, start_time)
SELECT
  e.id,
  t.name,
  t.length_km,
  t.age_limit,
  t.max_participants,
  t.start_time
FROM events e
CROSS JOIN dist_template t;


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
  make_interval(secs => GREATEST(0, (round(d.length_km * m.frac * 600))::int)) AS time_limit, -- 10 мин/км
  m.order_number
FROM distances d
CROSS JOIN marks m;

WITH candidate AS (
  SELECT
    gs AS bib,
    (1 + floor(random() * 1000))::bigint AS user_id,
    (1 + floor(random() * 800))::bigint  AS distance_id
  FROM generate_series(1, 12000) gs
),
dedup AS (
  SELECT DISTINCT ON (user_id, distance_id)
    bib, user_id, distance_id
  FROM candidate
  ORDER BY user_id, distance_id, bib
),
picked AS (
  SELECT * FROM dedup ORDER BY random() LIMIT 7000
),
joined AS (
  SELECT
    p.bib,
    p.user_id,
    d.id AS distance_id,
    d.event_id,
    e.event_date
  FROM picked p
  JOIN distances d ON d.id = p.distance_id
  JOIN events e ON e.id = d.event_id
)
INSERT INTO registrations(user_id, event_id, distance_id, registration_date, status, bib_number, medical_approved)
SELECT
  s.user_id,
  s.event_id,
  s.distance_id,
  (s.event_date::timestamptz - make_interval(days => (1 + (random()*60)::int))) AS registration_date,
  s.status,
  s.bib::int AS bib_number,
  (s.status = 'confirmed') AND (random() < 0.90) AS medical_approved
FROM (
  SELECT
    j.*,
    CASE
      WHEN j.rnd < 0.10 THEN 'pending'
      WHEN j.rnd < 0.15 THEN 'cancelled'
      ELSE 'confirmed'
    END AS status
  FROM (
    SELECT j.*, random() AS rnd
    FROM joined j
  ) j
) s;


WITH reg AS (
  SELECT r.id AS registration_id, r.registration_date, d.length_km
  FROM registrations r
  JOIN distances d ON d.id = r.distance_id
  WHERE r.status = 'confirmed'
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
FROM amounts a;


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
),
ranked AS (
  SELECT
    wt.*,
    u.gender,
    CASE WHEN disq THEN NULL
         ELSE dense_rank() OVER (PARTITION BY event_id, distance_id, disq ORDER BY extract(epoch FROM finish_time))
    END AS place_overall,
    CASE WHEN disq THEN NULL
         ELSE dense_rank() OVER (PARTITION BY event_id, distance_id, u.gender, disq ORDER BY extract(epoch FROM finish_time))
    END AS place_gender
  FROM with_time wt
  JOIN users u ON u.id = wt.user_id
)
INSERT INTO results(registration_id, finish_time, place_overall, place_gender, disqualified)
SELECT
  registration_id,
  finish_time,
  place_overall,
  place_gender,
  disq
FROM ranked;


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
SELECT
  checkpoint_id,
  registration_id,
  pass_time,
  (random() > 0.01) AS is_valid
FROM calc;


INSERT INTO volunteers(full_name, phone, role, event_id, assigned_at)
SELECT
  format('Volunteer %s', gs) AS full_name,
  '+7' || lpad(((random()*9999999999)::bigint)::text, 10, '0') AS phone,
  (ARRAY['выдача стартовых пакетов','пункт питания','контроль трассы','инфо‑стойка','мед. помощь'])[1 + (random()*4)::int] AS role,
  (1 + floor(random() * 200))::bigint AS event_id,
  now() - make_interval(days => (random()*30)::int, secs => (random()*86400)::int) AS assigned_at
FROM generate_series(1, 700) gs;

COMMIT;


