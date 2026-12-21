\set ON_ERROR_STOP on

BEGIN;

\echo '[1/3] Неудачные платежи за период'

CREATE TEMP TABLE payments_index_demo (
  payment_status TEXT NOT NULL,
  payment_date TIMESTAMPTZ NOT NULL,
  amount NUMERIC(10,2) NOT NULL
) ON COMMIT DROP;

INSERT INTO payments_index_demo(payment_status, payment_date, amount)
SELECT
  CASE WHEN (i / 400) % 20 = 0 THEN 'failed' ELSE 'paid' END,
  TIMESTAMPTZ '2025-01-01 00:00:00+00'
    + (i % 400) * INTERVAL '24 hours'
    + (i / 400) * INTERVAL '1 second',
  500 + i % 1000
FROM generate_series(0, 399999) AS i;

CREATE INDEX idx_demo_payments_status ON payments_index_demo(payment_status);
CREATE INDEX idx_demo_payments_date ON payments_index_demo(payment_date);
ANALYZE payments_index_demo;

\echo 'До: отдельные индексы по дате и статусу'
EXPLAIN (ANALYZE, BUFFERS)
SELECT payment_date, amount
FROM payments_index_demo
WHERE payment_status = 'failed'
  AND payment_date >= TIMESTAMPTZ '2025-06-01 00:00:00+00'
  AND payment_date <  TIMESTAMPTZ '2025-07-01 00:00:00+00'
ORDER BY payment_date
LIMIT 100;

CREATE INDEX idx_demo_payments_status_date
  ON payments_index_demo(payment_status, payment_date);

\echo 'После: составной индекс (payment_status, payment_date)'
EXPLAIN (ANALYZE, BUFFERS)
SELECT payment_date, amount
FROM payments_index_demo
WHERE payment_status = 'failed'
  AND payment_date >= TIMESTAMPTZ '2025-06-01 00:00:00+00'
  AND payment_date <  TIMESTAMPTZ '2025-07-01 00:00:00+00'
ORDER BY payment_date
LIMIT 100;

-- Заявки моделируют 120 мероприятий по три дистанции на каждом.
CREATE TEMP TABLE registrations_index_demo (
  id BIGINT PRIMARY KEY,
  event_id BIGINT NOT NULL,
  distance_id BIGINT NOT NULL,
  status TEXT NOT NULL,
  bib_number INTEGER NOT NULL,
  registration_date TIMESTAMPTZ NOT NULL
) ON COMMIT DROP;

INSERT INTO registrations_index_demo
  (id, event_id, distance_id, status, bib_number, registration_date)
SELECT
  n + 1,
  n % 120 + 1,
  (n % 120) * 3 + (n / 120) % 3 + 1,
  CASE (n / 360) % 10
    WHEN 0 THEN 'cancelled'
    WHEN 1 THEN 'pending'
    ELSE 'confirmed'
  END,
  n + 1000,
  TIMESTAMPTZ '2025-01-01 00:00:00+00'
    + ((n * 37) % 120000) * INTERVAL '1 minute'
FROM generate_series(0, 179999) AS n;

ANALYZE registrations_index_demo;

\echo
\echo '[2/3] Подтверждённые заявки по мероприятию и дистанции'
\echo 'До: без индекса по мероприятию, дистанции и статусу'
EXPLAIN (ANALYZE, BUFFERS)
SELECT id, bib_number, status
FROM registrations_index_demo
WHERE event_id = 42
  AND distance_id = 124
  AND status = 'confirmed';

CREATE INDEX idx_demo_registrations_event_distance_status
  ON registrations_index_demo(event_id, distance_id, status);

\echo 'После: составной индекс (event_id, distance_id, status)'
EXPLAIN (ANALYZE, BUFFERS)
SELECT id, bib_number, status
FROM registrations_index_demo
WHERE event_id = 42
  AND distance_id = 124
  AND status = 'confirmed';

\echo
\echo '[3/3] Последние 50 заявок'
\echo 'До: без индекса под порядок вывода'
EXPLAIN (ANALYZE, BUFFERS)
SELECT id, bib_number, registration_date
FROM registrations_index_demo
ORDER BY registration_date DESC NULLS LAST, id DESC
LIMIT 50;

-- Экспериментальный индекс для запроса списка заявок в FastAPI.
CREATE INDEX idx_demo_registrations_date_id
  ON registrations_index_demo(registration_date DESC NULLS LAST, id DESC);

\echo 'После: индекс (registration_date DESC NULLS LAST, id DESC)'
EXPLAIN (ANALYZE, BUFFERS)
SELECT id, bib_number, registration_date
FROM registrations_index_demo
ORDER BY registration_date DESC NULLS LAST, id DESC
LIMIT 50;

COMMIT;
