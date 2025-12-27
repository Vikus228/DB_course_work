\set ON_ERROR_STOP on

-- defaults (если не передали через -v)
\if :{?users} \else \set users 1000 \endif
\if :{?events} \else \set events 200 \endif
\if :{?regs} \else \set regs 7000 \endif
\if :{?volunteers} \else \set volunteers 700 \endif
\if :{?batch} \else \set batch 1000 \endif
\if :{?seed} \else \set seed 42 \endif
\if :{?clear} \else \set clear true \endif

-- создаём/обновляем процедуры (безопасно: CREATE OR REPLACE)
\i db/batch_load.sql

CALL batch_load(
  p_users      => :users,
  p_events     => :events,
  p_regs       => :regs,
  p_volunteers => :volunteers,
  p_batch_size => :batch,
  p_seed       => :seed,
  p_clear      => :clear
);

-- быстрый отчёт по последнему прогону
SELECT *
FROM load_runs
ORDER BY id DESC
LIMIT 1;

SELECT stage, count(*) AS errors
FROM load_errors
WHERE run_id = (SELECT id FROM load_runs ORDER BY id DESC LIMIT 1)
GROUP BY stage
ORDER BY errors DESC, stage;


