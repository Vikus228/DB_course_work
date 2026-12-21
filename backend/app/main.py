from __future__ import annotations

from pathlib import Path
from typing import Literal

from fastapi import Depends, FastAPI, HTTPException
from fastapi.staticfiles import StaticFiles
from sqlalchemy import bindparam, func, select, text
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session
from sqlalchemy.dialects.postgresql import JSONB, insert

from app import __version__
from app.crud import make_crud_router
from app.db import SessionLocal, engine
from app.models import Distance, Event, Registration, User
from app.schemas import (
    BatchImportRequest,
    DistanceOut,
    EventCreate,
    EventOut,
    EventUpdate,
    RegistrationCreate,
    RegistrationFromForm,
    RegistrationOut,
    RegistrationUpdate,
    UserCreate,
    UserOut,
    UserUpdate,
)


def get_db():
    db = SessionLocal()
    try:
        yield db
    finally:
        db.close()


app = FastAPI(title="Marathon Backend API", version=__version__)


@app.get("/health")
def health():
    return {"status": "ok", "version": __version__}


@app.get("/db-health")
def db_health():
    try:
        with engine.connect() as conn:
            conn.execute(text("SELECT 1"))
        return {"db": "ok"}
    except Exception as e:
        raise HTTPException(status_code=503, detail=f"db not ready: {e}")


# =========================
# CRUD: users
# =========================
@app.get("/api/users", tags=["users"], response_model=list[UserOut])
def list_users(
    limit: int = 20, offset: int = 0, email: str | None = None, full_name: str | None = None,
    db: Session = Depends(get_db),
):
    query = db.query(User)
    if email is not None:
        query = query.filter(func.lower(User.email) == email.strip().lower())
    if full_name is not None:
        query = query.filter(User.full_name.icontains(full_name, autoescape=True))
    return query.order_by(User.id.asc()).offset(max(0, offset)).limit(max(1, min(limit, 200))).all()


@app.get("/api/users/{user_id}", tags=["users"], response_model=UserOut)
def get_user(user_id: int, db: Session = Depends(get_db)):
    obj = db.get(User, user_id)
    if not obj:
        raise HTTPException(status_code=404, detail="user not found")
    return obj


@app.post("/api/users", tags=["users"], response_model=UserOut, status_code=201)
def create_user(payload: UserCreate, db: Session = Depends(get_db)):
    obj = User(**payload.model_dump())
    db.add(obj)
    try:
        db.commit()
    except IntegrityError as e:
        db.rollback()
        raise HTTPException(status_code=400, detail=f"integrity error: {e.orig}")
    db.refresh(obj)
    return obj


@app.patch("/api/users/{user_id}", tags=["users"], response_model=UserOut)
def update_user(user_id: int, payload: UserUpdate, db: Session = Depends(get_db)):
    obj = db.get(User, user_id)
    if not obj:
        raise HTTPException(status_code=404, detail="user not found")
    for k, v in payload.model_dump(exclude_unset=True).items():
        setattr(obj, k, v)
    try:
        db.commit()
    except IntegrityError as e:
        db.rollback()
        raise HTTPException(status_code=400, detail=f"integrity error: {e.orig}")
    db.refresh(obj)
    return obj


@app.delete("/api/users/{user_id}", tags=["users"], status_code=204)
def delete_user(user_id: int, db: Session = Depends(get_db)):
    obj = db.get(User, user_id)
    if not obj:
        raise HTTPException(status_code=404, detail="user not found")
    db.delete(obj)
    db.commit()
    return None


# =========================
# CRUD: events
# =========================
@app.get("/api/events", tags=["events"], response_model=list[EventOut])
def list_events(
    limit: int = 20, offset: int = 0, name: str | None = None,
    status: Literal["planned", "open", "closed", "finished"] | None = None,
    db: Session = Depends(get_db),
):
    query = db.query(Event)
    if name is not None:
        query = query.filter(Event.name.icontains(name, autoescape=True))
    if status is not None:
        query = query.filter(Event.status == status)
    return query.order_by(Event.event_date.desc(), Event.id.desc()).offset(max(0, offset)).limit(max(1, min(limit, 200))).all()


@app.get("/api/demo/events", tags=["demo"])
def list_demo_events(db: Session = Depends(get_db)):
    query = (
        select(
            Event.id, Event.name, Event.event_date, Event.location, Event.status,
            ((Event.status == "open") & (Event.event_date >= func.current_date())).label("registration_open"),
        )
        .where(Event.description.startswith("demo:pulse:"))
        .order_by(Event.event_date, Event.id)
    )
    return db.execute(query).mappings().all()


@app.get("/api/events/{event_id}/distances", tags=["events"], response_model=list[DistanceOut])
def list_distances(event_id: int, db: Session = Depends(get_db)):
    if db.get(Event, event_id) is None:
        raise HTTPException(status_code=404, detail="event not found")
    return (
        db.query(Distance)
        .filter(Distance.event_id == event_id)
        .order_by(Distance.length_km, Distance.id)
        .all()
    )


@app.get("/api/events/{event_id}", tags=["events"], response_model=EventOut)
def get_event(event_id: int, db: Session = Depends(get_db)):
    obj = db.get(Event, event_id)
    if not obj:
        raise HTTPException(status_code=404, detail="event not found")
    return obj


@app.post("/api/events", tags=["events"], response_model=EventOut, status_code=201)
def create_event(payload: EventCreate, db: Session = Depends(get_db)):
    obj = Event(**payload.model_dump())
    db.add(obj)
    try:
        db.commit()
    except IntegrityError as e:
        db.rollback()
        raise HTTPException(status_code=400, detail=f"integrity error: {e.orig}")
    db.refresh(obj)
    return obj


@app.patch("/api/events/{event_id}", tags=["events"], response_model=EventOut)
def update_event(event_id: int, payload: EventUpdate, db: Session = Depends(get_db)):
    obj = db.get(Event, event_id)
    if not obj:
        raise HTTPException(status_code=404, detail="event not found")
    for k, v in payload.model_dump(exclude_unset=True).items():
        setattr(obj, k, v)
    try:
        db.commit()
    except IntegrityError as e:
        db.rollback()
        raise HTTPException(status_code=400, detail=f"integrity error: {e.orig}")
    db.refresh(obj)
    return obj


@app.delete("/api/events/{event_id}", tags=["events"], status_code=204)
def delete_event(event_id: int, db: Session = Depends(get_db)):
    obj = db.get(Event, event_id)
    if not obj:
        raise HTTPException(status_code=404, detail="event not found")
    db.delete(obj)
    db.commit()
    return None


# =========================
# CRUD: registrations
# =========================
@app.get("/api/registrations", tags=["registrations"], response_model=list[RegistrationOut])
def list_registrations(
    limit: int = 20, offset: int = 0, user_id: int | None = None, event_id: int | None = None,
    distance_id: int | None = None, bib_number: int | None = None,
    status: Literal["pending", "confirmed", "cancelled"] | None = None,
    db: Session = Depends(get_db),
):
    filters = {Registration.user_id: user_id, Registration.event_id: event_id,
               Registration.distance_id: distance_id, Registration.bib_number: bib_number,
               Registration.status: status}
    query = db.query(Registration).filter(*(column == value for column, value in filters.items() if value is not None))
    return (
        query
        .order_by(Registration.registration_date.desc().nullslast(), Registration.id.desc())
        .offset(max(0, offset))
        .limit(max(1, min(limit, 200)))
        .all()
    )


@app.get("/api/registrations/{registration_id}", tags=["registrations"], response_model=RegistrationOut)
def get_registration(registration_id: int, db: Session = Depends(get_db)):
    obj = db.get(Registration, registration_id)
    if not obj:
        raise HTTPException(status_code=404, detail="registration not found")
    return obj


def require_open_event(db: Session, event_id: int, distance_id: int) -> None:
    event = db.scalar(select(Event).where(Event.id == event_id).with_for_update(read=True))
    if event is None:
        raise HTTPException(status_code=404, detail="event_not_found")
    today = db.scalar(select(func.current_date()))
    if event.status != "open" or event.event_date < today:
        raise HTTPException(status_code=409, detail="registration_closed")
    distance = db.get(Distance, distance_id)
    if distance is None or distance.event_id != event_id:
        raise HTTPException(status_code=400, detail="invalid_event_distance")


@app.post("/api/demo/registrations", tags=["demo"], response_model=RegistrationOut, status_code=201)
def register_from_form(payload: RegistrationFromForm, db: Session = Depends(get_db)):
    require_open_event(db, payload.event_id, payload.distance_id)
    # Сериализуем выдачу свободного номера с обычными вставками и пакетным импортом.
    db.execute(text("LOCK TABLE registrations IN SHARE ROW EXCLUSIVE MODE"))
    email = payload.email.lower()
    full_name = " ".join((payload.first_name + " " + payload.last_name).split())
    matching_users = db.scalars(select(User).where(func.lower(User.email) == email).limit(2)).all()
    if not matching_users:
        user = db.scalars(
            insert(User).values(email=email, full_name=full_name, password_hash="!")
            .on_conflict_do_nothing(index_elements=[User.email])
            .returning(User)
        ).first()
        if user is None:
            user = db.scalar(select(User).where(User.email == email))
    else:
        if len(matching_users) > 1:
            raise HTTPException(status_code=409, detail="email_ambiguous")
        user = matching_users[0]

    if " ".join(user.full_name.split()).casefold() != full_name.casefold():
        raise HTTPException(status_code=409, detail="email_name_mismatch")

    last_bib = db.scalar(select(func.max(Registration.bib_number))) or 0
    if last_bib >= 2147483647:
        raise HTTPException(status_code=409, detail="bib_number_exhausted")
    obj = Registration(
        user_id=user.id,
        event_id=payload.event_id,
        distance_id=payload.distance_id,
        bib_number=max(last_bib, 0) + 1,
        status="pending",
    )
    db.add(obj)
    try:
        db.commit()
    except IntegrityError as error:
        constraint = error.orig.diag.constraint_name
        db.rollback()
        if constraint == "uq_reg_user_distance":
            raise HTTPException(status_code=409, detail="duplicate_registration") from error
        raise HTTPException(status_code=400, detail="registration_integrity_error") from error
    db.refresh(obj)
    return obj


@app.post("/api/registrations", tags=["registrations"], response_model=RegistrationOut, status_code=201)
def create_registration(payload: RegistrationCreate, db: Session = Depends(get_db)):
    require_open_event(db, payload.event_id, payload.distance_id)
    obj = Registration(**payload.model_dump())
    db.add(obj)
    try:
        db.commit()
    except IntegrityError as e:
        db.rollback()
        raise HTTPException(status_code=400, detail=f"integrity error: {e.orig}")
    db.refresh(obj)
    return obj


@app.patch("/api/registrations/{registration_id}", tags=["registrations"], response_model=RegistrationOut)
def update_registration(registration_id: int, payload: RegistrationUpdate, db: Session = Depends(get_db)):
    obj = db.get(Registration, registration_id)
    if not obj:
        raise HTTPException(status_code=404, detail="registration not found")
    for k, v in payload.model_dump(exclude_unset=True).items():
        setattr(obj, k, v)
    try:
        db.commit()
    except IntegrityError as e:
        db.rollback()
        raise HTTPException(status_code=400, detail=f"integrity error: {e.orig}")
    db.refresh(obj)
    return obj


@app.delete("/api/registrations/{registration_id}", tags=["registrations"], status_code=204)
def delete_registration(registration_id: int, db: Session = Depends(get_db)):
    obj = db.get(Registration, registration_id)
    if not obj:
        raise HTTPException(status_code=404, detail="registration not found")
    db.delete(obj)
    db.commit()
    return None


# =========================
# Сложные SQL-запросы (отчёты/аналитика) + вызов функции БД
# =========================
@app.get("/api/reports/participants-results", tags=["reports"])
def report_participants_results(event_id: int | None = None, distance_id: int | None = None, db: Session = Depends(get_db)):
    sql = "SELECT * FROM vw_participants_results WHERE 1=1"
    params: dict = {}
    if event_id is not None:
        sql += " AND event_id = :event_id"
        params["event_id"] = event_id
    if distance_id is not None:
        sql += " AND distance_id = :distance_id"
        params["distance_id"] = distance_id
    sql += " ORDER BY registration_status, bib_number"
    rows = db.execute(text(sql), params).mappings().all()
    return rows


@app.get("/api/reports/distance-statistics", tags=["reports"])
def report_distance_statistics(event_id: int | None = None, db: Session = Depends(get_db)):
    sql = "SELECT * FROM vw_distance_statistics"
    params: dict = {}
    if event_id is not None:
        sql += " WHERE event_id = :event_id"
        params["event_id"] = event_id
    sql += " ORDER BY length_km, distance_id"
    return db.execute(text(sql), params).mappings().all()


@app.get("/api/reports/financial", tags=["reports"])
def report_financial(event_id: int | None = None, db: Session = Depends(get_db)):
    sql = "SELECT * FROM vw_financial_report"
    params: dict = {}
    if event_id is not None:
        sql += " WHERE event_id = :event_id"
        params["event_id"] = event_id
    sql += " ORDER BY event_id, length_km, distance_id"
    return db.execute(text(sql), params).mappings().all()


@app.post("/api/db/batch-load")
def call_batch_load(
    users: int = 1000,
    events: int = 200,
    regs: int = 7000,
    volunteers: int = 700,
    batch: int = 1000,
    seed: int = 42,
    clear: bool = True,
    db: Session = Depends(get_db),
):
    db.execute(
        text(
            "CALL batch_load("
            "p_users=>:users, p_events=>:events, p_regs=>:regs, p_volunteers=>:volunteers, "
            "p_batch_size=>:batch, p_seed=>:seed, p_clear=>:clear)"
        ),
        {"users": users, "events": events, "regs": regs, "volunteers": volunteers, "batch": batch, "seed": seed, "clear": clear},
    )
    db.commit()
    return {"status": "ok"}


# =========================
# Batch-import (endpoint один)
# =========================
@app.post("/api/batch-import", status_code=201)
def batch_import(payload: BatchImportRequest, db: Session = Depends(get_db)):
    items: list[RegistrationCreate] = payload.registrations
    run_id = None
    try:
        stmt = text(
            "INSERT INTO load_runs(status, parameters) "
            "VALUES ('running', :params) RETURNING id"
        ).bindparams(bindparam("params", type_=JSONB))
        run_id = db.execute(
            stmt,
            {"params": {"endpoint": "/api/batch-import", "table": "registrations", "count": len(items)}},
        ).scalar_one()
        db.commit()
    except Exception:
        db.rollback()
        run_id = None

    try:
        with db.begin():
            for it in items:
                require_open_event(db, it.event_id, it.distance_id)
                db.add(Registration(**it.model_dump()))
    except Exception as e:
        db.rollback()
        # логируем ошибку (отдельной транзакцией)
        if run_id is not None:
            try:
                db.execute(
                    text(
                        "INSERT INTO load_errors(run_id, stage, message, detail, created_at) "
                        "VALUES (:run_id, 'api_batch_import', :msg, :detail, now())"
                    ),
                    {"run_id": run_id, "msg": str(e), "detail": repr(e)},
                )
                db.execute(
                    text("UPDATE load_runs SET finished_at=now(), status='failed' WHERE id=:run_id"),
                    {"run_id": run_id},
                )
                db.commit()
            except Exception:
                db.rollback()
        raise HTTPException(status_code=400, detail=f"batch-import failed: {e}")

    if run_id is not None:
        db.execute(
            text("UPDATE load_runs SET finished_at=now(), status='success' WHERE id=:run_id"),
            {"run_id": run_id},
        )
        db.commit()
    return {"status": "ok", "inserted": len(items), "run_id": run_id}

app.include_router(make_crud_router(get_db))

app.mount(
    "/demo",
    StaticFiles(directory=Path(__file__).with_name("demo"), html=True),
    name="demo",
)
