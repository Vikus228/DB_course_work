# Курсовой проект по БД: «Система массовых забегов»

База данных рассчитана на **PostgreSQL 14+**.

## Что внутри

- `db/ddl.sql` — создание таблиц, ограничений, индексов, триггеров аудита (DDL)
- `db/dml.sql` — заполнение тестовыми данными (DML)
- `db/batch_load.sql` — батчевая загрузка с параметрами + лог ошибок (таблицы `load_runs`/`load_errors`)
- `db/run_batch_load.sql` — удобный запуск батч-загрузки через `psql -v ...`
- `db/queries.sql` — готовые JOIN/агрегатные запросы для отчётов
- `db/explain_analyze.sql` — сценарий EXPLAIN ANALYZE “до/после индекса”
- `backend/` — Backend API (FastAPI) для работы с БД из приложения

## Быстрый запуск (через psql)

1. Создайте БД (один раз):

```bash
createdb marathon_db
```

2. Примените схему и заполнение:

```bash
psql -d marathon_db -f db/ddl.sql
psql -d marathon_db -f db/dml.sql
```

3. Проверка объёмов:

```bash
psql -d marathon_db -c "\dt+"
psql -d marathon_db -c "select 'users' t, count(*) from users
union all select 'roles', count(*) from roles
union all select 'user_roles', count(*) from user_roles
union all select 'events', count(*) from events
union all select 'distances', count(*) from distances
union all select 'checkpoints', count(*) from checkpoints
union all select 'registrations', count(*) from registrations
union all select 'payments', count(*) from payments
union all select 'results', count(*) from results
union all select 'checkpoint_results', count(*) from checkpoint_results
union all select 'volunteers', count(*) from volunteers
union all select 'audit_log', count(*) from audit_log
order by 1;"
```

## Запуск через Docker (если нет локального PostgreSQL)

В репозитории есть `docker-compose.yml`.

```bash
docker compose up -d
docker exec -i marathon-postgres psql -U postgres -d marathon_db < db/ddl.sql
docker exec -i marathon-postgres psql -U postgres -d marathon_db -v users=1000 -v events=200 -v regs=7000 -v volunteers=700 -v batch=500 -v seed=42 -v clear=true < db/run_batch_load.sql
```

## Docker Compose: 2 контейнера (PostgreSQL + Backend API)

В `docker-compose.yml` **обязательно**:

- **`services`**: минимум 2 сервиса (`postgres`, `backend`)
- **`environment`**: параметры БД (в `postgres`) и параметры подключения (в `backend`)
- **`ports`**: публикация портов (обычно `5432` и `8000`)
- **`volumes`**: как минимум volume для данных Postgres (`/var/lib/postgresql/data`)
- **`depends_on` + healthcheck**: чтобы backend стартовал после готовности БД

Проверка:

- `http://localhost:8000/health`
- `http://localhost:8000/db-health`

Swagger (FastAPI):

- `http://localhost:8000/docs`
- `http://localhost:8000/openapi.json`

Минимальные endpoints (CRUD):

- `GET/POST/PATCH/DELETE /api/users`
- `GET/POST/PATCH/DELETE /api/events`
- `GET/POST/PATCH/DELETE /api/registrations`

Отчёты/аналитика (сложные SQL через VIEW):

- `GET /api/reports/participants-results`
- `GET /api/reports/distance-statistics`
- `GET /api/reports/financial`

Вызов функции БД:

- `POST /api/db/batch-load`

Batch-import (транзакционно, с логированием в `load_runs/load_errors`):

- `POST /api/batch-import`

## Запросы (JOIN и агрегаты)

```bash
psql -d marathon_db -v event_id=1 -v distance_id=1 -f db/queries.sql
```

## VIEW (представления)

После применения `db/schema.sql` доступны:

- `vw_participants_results` — участники + результаты + оплата (по регистрации)
- `vw_distance_statistics` — статистика по дистанциям (event+distance)
- `vw_financial_report` — финансовый отчёт (event+distance)

## EXPLAIN ANALYZE (оптимизация)

```bash
psql -d marathon_db -v event_id=1 -f db/explain_analyze.sql
```
