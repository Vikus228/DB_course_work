
\set ON_ERROR_STOP on
\timing on
\if :{?event_id} \else \set event_id 1 \endif

DROP INDEX IF EXISTS idx_payments_status_date;

EXPLAIN (ANALYZE, BUFFERS)
SELECT
  p.payment_status,
  count(*) AS cnt,
  sum(p.amount) AS total_amount
FROM payments p
JOIN registrations r ON r.id = p.registration_id
WHERE r.event_id = :event_id
  AND p.payment_date >= now() - interval '90 days'
GROUP BY p.payment_status
ORDER BY cnt DESC;

CREATE INDEX idx_payments_status_date ON payments(payment_status, payment_date);

EXPLAIN (ANALYZE, BUFFERS)
SELECT
  p.payment_status,
  count(*) AS cnt,
  sum(p.amount) AS total_amount
FROM payments p
JOIN registrations r ON r.id = p.registration_id
WHERE r.event_id = :event_id
  AND p.payment_date >= now() - interval '90 days'
GROUP BY p.payment_status
ORDER BY cnt DESC;


