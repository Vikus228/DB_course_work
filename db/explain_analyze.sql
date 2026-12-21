\set ON_ERROR_STOP on

BEGIN;

-- На небольшом наборе проекта план может отличаться. Для воспроизводимого
-- сравнения используем временную таблицу с теми же полями и индексами.
CREATE TEMP TABLE payments_index_demo (
  payment_status TEXT NOT NULL,
  payment_date TIMESTAMPTZ NOT NULL,
  amount NUMERIC(10,2) NOT NULL
) ON COMMIT DROP;

-- 400 дат, по 1000 платежей на дату. Каждый двадцатый платёж не прошёл.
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

\echo 'До составного индекса'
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

\echo 'После добавления составного индекса'
EXPLAIN (ANALYZE, BUFFERS)
SELECT payment_date, amount
FROM payments_index_demo
WHERE payment_status = 'failed'
  AND payment_date >= TIMESTAMPTZ '2025-06-01 00:00:00+00'
  AND payment_date <  TIMESTAMPTZ '2025-07-01 00:00:00+00'
ORDER BY payment_date
LIMIT 100;

COMMIT;
