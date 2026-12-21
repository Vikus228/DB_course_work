\set ON_ERROR_STOP on
BEGIN;

-- Добавляет отдельный учебный набор и сохраняет существующие данные.
-- Повторный запуск использует те же мероприятия и пары участник–дистанция.
LOCK TABLE registrations IN SHARE ROW EXCLUSIVE MODE;

CREATE TEMP TABLE demo_event_seed ON COMMIT DROP AS
SELECT * FROM (VALUES
  (1, 'Забег по набережной',   'Казань',          -36, 'finished'),
  (2, 'Старт в Парке Горького','Москва',          -28, 'finished'),
  (3, 'Невский полумарафон',   'Санкт-Петербург', -20, 'finished'),
  (4, 'Осенний городской бег','Екатеринбург',    -12, 'finished'),
  (5, 'Забег на Воробьёвых горах','Москва',        10, 'open'),
  (6, 'Огни вечерней Казани',  'Казань',           18, 'open'),
  (7, 'Приморский старт',      'Санкт-Петербург',  26, 'open'),
  (8, 'Сочинский полумарафон', 'Сочи',             35, 'open')
) AS seed(n, name, location, days_from_today, status);

INSERT INTO events(name, event_date, location, description, status)
SELECT name, current_date + days_from_today, location, 'demo:pulse:' || n, status
FROM demo_event_seed s
WHERE NOT EXISTS (SELECT 1 FROM events e WHERE e.description = 'demo:pulse:' || s.n)
ORDER BY n;

CREATE TEMP TABLE demo_events ON COMMIT DROP AS
SELECT s.n, e.id, e.event_date, e.status
FROM demo_event_seed s JOIN events e ON e.description = 'demo:pulse:' || s.n;

INSERT INTO roles(role_name, description, is_system)
VALUES ('runner', 'Участник забега', TRUE),
       ('organizer', 'Организатор', TRUE),
       ('admin', 'Администратор', TRUE)
ON CONFLICT (role_name) DO NOTHING;

CREATE TEMP TABLE demo_person_seed ON COMMIT DROP AS
SELECT n, 'pulse-runner-' || n || '@example.test' AS email,
       (ARRAY['Александр','Дмитрий','Илья','Максим','Евгений','Михаил','Артём','Никита',
              'Анна','Мария','Софья','Елена','Дарья','Полина','Алина','Ольга'])[(n - 1) % 16 + 1]
       || ' ' ||
       (ARRAY['Кузнецов','Соколов','Романов','Иванов','Волков','Орлов','Морозов','Попов'])[(n * 3 / 16) % 8 + 1]
       || CASE WHEN (n - 1) % 16 >= 8 THEN 'а' ELSE '' END AS full_name,
       CASE WHEN (n - 1) % 16 < 8 THEN 'male' ELSE 'female' END AS gender
FROM generate_series(1, 64) n;

INSERT INTO users(email, password_hash, full_name, gender, birth_date)
SELECT email, '!', full_name, gender, date '1985-01-01' + n * 119
FROM demo_person_seed ORDER BY n
ON CONFLICT (email) DO NOTHING;

INSERT INTO user_roles(user_id, role_id)
SELECT u.id, ro.id FROM demo_person_seed s JOIN users u USING (email)
CROSS JOIN roles ro WHERE ro.role_name = 'runner'
ON CONFLICT (user_id, role_id) DO NOTHING;

INSERT INTO distances(event_id, name, length_km, age_limit, max_participants, start_time)
SELECT e.id, t.name, t.km, t.age_limit, 250, t.start_time
FROM demo_events e CROSS JOIN (VALUES
  ('5 км', 5.00, 12, time '09:00'),
  ('10 км', 10.00, 14, time '09:30'),
  ('Полумарафон', 21.10, 16, time '10:00')
) AS t(name, km, age_limit, start_time)
ON CONFLICT (event_id, name) DO NOTHING;

CREATE TEMP TABLE demo_distances ON COMMIT DROP AS
SELECT d.id, e.id AS event_id, e.event_date, e.status, d.length_km, d.start_time,
       row_number() OVER (ORDER BY e.n, d.length_km) AS ordinal
FROM demo_events e JOIN distances d ON d.event_id = e.id
WHERE d.name IN ('5 км', '10 км', 'Полумарафон');

INSERT INTO checkpoints(distance_id, name, km_mark, order_number)
SELECT d.id, v.name, round(d.length_km * v.fraction, 2), v.position
FROM demo_distances d CROSS JOIN (VALUES
  (1, 'Четверть трассы', 0.25), (2, 'Середина трассы', 0.50),
  (3, 'Три четверти трассы', 0.75), (4, 'Финиш', 1.00)
) AS v(position, name, fraction)
ON CONFLICT (distance_id, order_number) DO NOTHING;

CREATE TEMP TABLE demo_entries ON COMMIT DROP AS
SELECT d.id AS distance_id, u.id AS user_id, slot.n AS slot
FROM demo_distances d CROSS JOIN generate_series(1, 45) AS slot(n)
JOIN demo_person_seed s ON s.n = 1 + (d.ordinal * 9 + slot.n - 1) % 64
JOIN users u ON u.email = s.email;

WITH missing AS (
  SELECT x.*, row_number() OVER (ORDER BY x.distance_id, x.slot) AS next_number
  FROM demo_entries x
  WHERE NOT EXISTS (
    SELECT 1 FROM registrations r
    WHERE r.user_id = x.user_id AND r.distance_id = x.distance_id
  )
), max_bib AS (
  SELECT greatest(coalesce(max(bib_number), 0), 0) AS last_number FROM registrations
)
INSERT INTO registrations(user_id, event_id, distance_id, registration_date, status, bib_number, medical_approved)
SELECT m.user_id, d.event_id, m.distance_id,
       least(now(), (d.event_date - (12 + m.slot % 9))::timestamptz),
       CASE WHEN m.slot % 11 = 0 THEN 'cancelled'
            WHEN m.slot % 6 = 0 THEN 'pending'
            ELSE 'confirmed' END,
       b.last_number + m.next_number, m.slot % 6 <> 0 AND m.slot % 11 <> 0
FROM missing m JOIN demo_distances d ON d.id = m.distance_id CROSS JOIN max_bib b;

INSERT INTO payments(registration_id, amount, payment_date, payment_method, payment_status, transaction_id)
SELECT r.id,
       CASE WHEN d.length_km = 5 THEN 500 WHEN d.length_km = 10 THEN 900 ELSE 1400 END,
       least(now(), r.registration_date + interval '1 day'),
       CASE WHEN x.slot % 3 = 0 THEN 'sbp' ELSE 'card' END,
       CASE WHEN r.status = 'cancelled' THEN 'refunded'
            WHEN x.slot % 13 = 0 THEN 'failed'
            ELSE 'paid' END,
       'pulse-demo-' || r.id
FROM demo_entries x JOIN demo_distances d ON d.id = x.distance_id
JOIN registrations r ON r.distance_id = x.distance_id AND r.user_id = x.user_id
WHERE r.status IN ('confirmed', 'cancelled')
ON CONFLICT (registration_id) DO NOTHING;

WITH finishers AS (
  SELECT r.id AS registration_id, d.id AS distance_id, u.gender, x.slot,
         d.event_date, d.start_time,
         make_interval(secs => round(d.length_km * (259 + x.slot * 4 + d.ordinal % 6))::int) AS elapsed,
         x.slot % 17 = 0 AS disqualified
  FROM demo_entries x JOIN demo_distances d ON d.id = x.distance_id
  JOIN registrations r ON r.distance_id = x.distance_id AND r.user_id = x.user_id
  JOIN users u ON u.id = r.user_id
  JOIN payments p ON p.registration_id = r.id AND p.payment_status = 'paid'
  WHERE d.status = 'finished' AND d.event_date < current_date AND r.status = 'confirmed'
), ranked AS (
  SELECT *,
         dense_rank() OVER (PARTITION BY distance_id, disqualified ORDER BY elapsed) AS overall,
         dense_rank() OVER (PARTITION BY distance_id, gender, disqualified ORDER BY elapsed) AS by_gender
  FROM finishers
)
INSERT INTO results(registration_id, finish_time, place_overall, place_gender, disqualified, recorded_at)
SELECT registration_id, elapsed, CASE WHEN NOT disqualified THEN overall END,
       CASE WHEN NOT disqualified THEN by_gender END, disqualified,
       (event_date + start_time + elapsed)::timestamptz
FROM ranked
ON CONFLICT (registration_id) DO NOTHING;

INSERT INTO checkpoint_results(checkpoint_id, registration_id, pass_time)
SELECT c.id, r.id, res.finish_time * (c.order_number / 4.0)
FROM demo_entries x
JOIN registrations r ON r.distance_id = x.distance_id AND r.user_id = x.user_id
JOIN results res ON res.registration_id = r.id
JOIN checkpoints c ON c.distance_id = r.distance_id
WHERE NOT res.disqualified
ON CONFLICT (checkpoint_id, registration_id) DO NOTHING;

INSERT INTO volunteers(full_name, role, event_id)
SELECT v.full_name, v.role, e.id
FROM demo_events e CROSS JOIN (VALUES
  ('Вера Смирнова','Выдача стартовых номеров'), ('Олег Лебедев','Контроль трассы')
) AS v(full_name, role)
WHERE NOT EXISTS (
  SELECT 1 FROM volunteers existing
  WHERE existing.event_id = e.id AND existing.full_name = v.full_name
);

COMMIT;
