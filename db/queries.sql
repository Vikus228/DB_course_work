
\if :{?event_id} \else \set event_id 1 \endif
\if :{?distance_id} \else \set distance_id 1 \endif

-- Список участников забега (по мероприятию + дистанции)
SELECT
  e.id            AS event_id,
  e.name          AS event_name,
  e.event_date,
  e.location,
  d.id            AS distance_id,
  d.name          AS distance_name,
  d.length_km,
  r.id            AS registration_id,
  r.status        AS registration_status,
  r.bib_number,
  r.medical_approved,
  u.id            AS user_id,
  u.full_name,
  u.gender,
  u.birth_date,
  u.email,
  u.phone
FROM registrations r
JOIN users u      ON u.id = r.user_id
JOIN events e     ON e.id = r.event_id
JOIN distances d  ON d.id = r.distance_id
WHERE r.event_id = :event_id
  AND r.distance_id = :distance_id
ORDER BY r.status, r.bib_number, u.full_name;

-- Результаты по дистанции (с местами и временем)
SELECT
  e.id            AS event_id,
  e.name          AS event_name,
  d.id            AS distance_id,
  d.name          AS distance_name,
  d.length_km,
  u.id            AS user_id,
  u.full_name,
  u.gender,
  r.bib_number,
  res.finish_time,
  res.place_overall,
  res.place_gender,
  res.disqualified
FROM results res
JOIN registrations r ON r.id = res.registration_id
JOIN users u         ON u.id = r.user_id
JOIN distances d     ON d.id = r.distance_id
JOIN events e        ON e.id = r.event_id
WHERE r.event_id = :event_id
  AND r.distance_id = :distance_id
ORDER BY
  res.disqualified ASC,
  res.place_overall NULLS LAST,
  res.finish_time NULLS LAST,
  u.full_name;

-- Платёжная статистика (по мероприятию и дистанции)
SELECT
  e.id AS event_id,
  e.name AS event_name,
  d.id AS distance_id,
  d.name AS distance_name,
  count(*)                                         AS registrations_total,
  count(*) FILTER (WHERE r.status = 'confirmed')    AS registrations_confirmed,
  count(p.id)                                      AS payments_total,
  count(p.id) FILTER (WHERE p.payment_status='paid')      AS payments_paid,
  count(p.id) FILTER (WHERE p.payment_status='failed')    AS payments_failed,
  count(p.id) FILTER (WHERE p.payment_status='refunded')  AS payments_refunded,
  coalesce(sum(p.amount) FILTER (WHERE p.payment_status='paid'), 0) AS amount_paid,
  coalesce(sum(p.amount), 0) AS amount_all_statuses
FROM registrations r
JOIN events e     ON e.id = r.event_id
JOIN distances d  ON d.id = r.distance_id
LEFT JOIN payments p ON p.registration_id = r.id
WHERE r.event_id = :event_id
  AND r.distance_id = :distance_id
GROUP BY e.id, e.name, d.id, d.name
ORDER BY e.id, d.id;

-- Дополнительно: платёжная статистика по методам оплаты (по мероприятию)
SELECT
  e.id AS event_id,
  e.name AS event_name,
  p.payment_method,
  count(*) AS payments_cnt,
  sum(p.amount) FILTER (WHERE p.payment_status='paid') AS paid_sum,
  count(*) FILTER (WHERE p.payment_status='paid') AS paid_cnt
FROM payments p
JOIN registrations r ON r.id = p.registration_id
JOIN events e        ON e.id = r.event_id
WHERE r.event_id = :event_id
GROUP BY e.id, e.name, p.payment_method
ORDER BY payments_cnt DESC, p.payment_method;


-- Количество участников по дистанциям (по мероприятию)
SELECT
  d.id AS distance_id,
  d.name AS distance_name,
  d.length_km,
  count(*) AS registrations_total,
  count(*) FILTER (WHERE r.status='confirmed') AS confirmed_cnt,
  count(*) FILTER (WHERE r.status='cancelled') AS cancelled_cnt,
  count(*) FILTER (WHERE r.status='pending') AS pending_cnt
FROM registrations r
JOIN distances d ON d.id = r.distance_id
WHERE r.event_id = :event_id
GROUP BY d.id, d.name, d.length_km
ORDER BY d.length_km, d.name;

-- Среднее время прохождения (по дистанции и мероприятию)
-- Среднее считаем только по не дисквалифицированным и с заполненным временем.
SELECT
  e.id AS event_id,
  e.name AS event_name,
  d.id AS distance_id,
  d.name AS distance_name,
  count(*) FILTER (WHERE res.disqualified=false AND res.finish_time IS NOT NULL) AS finishers_cnt,
  make_interval(secs => round(avg(extract(epoch FROM res.finish_time)))::int) AS avg_finish_time
FROM results res
JOIN registrations r ON r.id = res.registration_id
JOIN distances d     ON d.id = r.distance_id
JOIN events e        ON e.id = r.event_id
WHERE r.event_id = :event_id
  AND r.distance_id = :distance_id
GROUP BY e.id, e.name, d.id, d.name;

-- ТОП-10 бегунов (по лучшему времени на выбранной дистанции среди всех мероприятий)
SELECT
  u.id AS user_id,
  u.full_name,
  u.gender,
  min(res.finish_time) AS best_finish_time,
  count(*) AS finishes_cnt
FROM results res
JOIN registrations r ON r.id = res.registration_id
JOIN users u         ON u.id = r.user_id
WHERE r.distance_id = :distance_id
  AND res.disqualified = FALSE
  AND res.finish_time IS NOT NULL
GROUP BY u.id, u.full_name, u.gender
HAVING count(*) >= 1
ORDER BY best_finish_time ASC
LIMIT 10;


