from functools import lru_cache
from typing import Annotated

from fastapi import APIRouter, Depends, HTTPException, Query, Response
from pydantic import BaseModel, Field, create_model
from sqlalchemy import MetaData, Table, delete, insert, select, update
from sqlalchemy.exc import DataError, IntegrityError
from sqlalchemy.orm import Session

from app.crud_schemas import (
    AuditLogCreate,
    AuditOperation,
    CheckpointCreate,
    CheckpointResultCreate,
    DistanceCreate,
    Id,
    LoadErrorCreate,
    LoadRunCreate,
    LoadStatus,
    PaymentCreate,
    PaymentStatus,
    RecordInput,
    ResultCreate,
    RoleCreate,
    UserRoleCreate,
    VolunteerCreate,
)
from app.db import engine
from app.models import Registration


class Pagination(BaseModel):
    limit: int = Field(default=20, ge=1, le=200)
    offset: int = Field(default=0, ge=0)


@lru_cache(maxsize=None)
def get_table(name):
    return Table(name, MetaData(), autoload_with=engine, resolve_fks=False)


def found(row):
    if row is None:
        raise HTTPException(404, detail="Запись не найдена")
    return row


def readable(table, row):
    data = dict(row)
    if table.name == "audit_log":
        for key in ("old_data", "new_data"):
            if isinstance(data[key], dict):
                data[key] = {field: value for field, value in data[key].items()
                             if field != "password_hash"}
    return data


def write(db, statement):
    try:
        row = found(db.execute(statement).mappings().one_or_none())
        db.commit()
        return row
    except (IntegrityError, DataError) as error:
        db.rollback()
        reason = error.orig.sqlstate
        constraint = error.orig.diag.constraint_name
        message = {
            "23502": "Обязательное поле получило NULL",
            "23503": "Связь нарушена: связанная строка отсутствует или ещё используется",
            "23505": "Нарушена уникальность записи",
            "23514": "Значение не прошло проверку CHECK",
        }.get(reason, "Значение выходит за допустимые пределы")
        raise HTTPException(
            409 if reason in {"23503", "23505"} else 422,
            detail={"message": message, "constraint": constraint, "sqlstate": reason},
        ) from error


def add_resource(router, dependency, name, create_body, filters):
    route = "/" + name.replace("_", "-")
    model_name = create_body.__name__.removesuffix("Create")
    fields = {
        key: field.rebuild_annotation()
        for key, field in create_body.model_fields.items()
    }
    update_body = create_model(
        model_name + "Update", __base__=RecordInput,
        **{key: (annotation, None) for key, annotation in fields.items()},
    )
    output = create_model(
        model_name + "Record",
        id=(Id, ...),
        **{key: (field.annotation, ...) for key, field in create_body.model_fields.items()},
    )
    filter_model = create_model(
        model_name + "Filters", __base__=Pagination,
        **{key: (annotation | None, None) for key, annotation in filters.items()},
    )

    @router.get(route, response_model=list[output], tags=[name],
                summary="Найти записи", operation_id=f"list_{name}")
    def list_records(query: Annotated[filter_model, Query()], db: Session = Depends(dependency)):
        table = get_table(name)
        statement = select(table)
        params = query.model_dump(exclude={"limit", "offset"}, exclude_none=True)
        if name == "payments" and params.keys() & {"event_id", "user_id", "distance_id"}:
            statement = statement.join(Registration, table.c.registration_id == Registration.id)
            for key in ("event_id", "user_id", "distance_id"):
                if key in params:
                    statement = statement.where(getattr(Registration, key) == params.pop(key))
        for key, value in params.items():
            statement = statement.where(table.c[key] == value)
        statement = statement.order_by(table.c.id.desc()).offset(query.offset).limit(query.limit)
        return [readable(table, row) for row in db.execute(statement).mappings()]

    @router.get(route + "/{record_id}", response_model=output, tags=[name],
                summary="Получить запись по ID", operation_id=f"get_{name}")
    def get_record(record_id: Id, db: Session = Depends(dependency)):
        table = get_table(name)
        row = db.execute(select(table).where(table.c.id == record_id)).mappings().one_or_none()
        return readable(table, found(row))

    @router.post(route, response_model=output, status_code=201, tags=[name],
                 summary="Создать запись", operation_id=f"create_{name}")
    def create_record(payload: create_body, db: Session = Depends(dependency)):
        table = get_table(name)
        statement = insert(table).values(**payload.model_dump(exclude_unset=True)).returning(*table.c)
        return readable(table, write(db, statement))

    @router.patch(route + "/{record_id}", response_model=output, tags=[name],
                  summary="Изменить указанные поля", operation_id=f"update_{name}")
    def update_record(record_id: Id, payload: update_body, db: Session = Depends(dependency)):
        table = get_table(name)
        values = payload.model_dump(exclude_unset=True)
        if not values:
            raise HTTPException(422, detail="Укажите хотя бы одно поле для изменения")
        statement = update(table).where(table.c.id == record_id).values(**values).returning(*table.c)
        return readable(table, write(db, statement))

    @router.delete(route + "/{record_id}", status_code=204, tags=[name],
                   summary="Удалить запись", operation_id=f"delete_{name}")
    def delete_record(record_id: Id, db: Session = Depends(dependency)):
        table = get_table(name)
        write(db, delete(table).where(table.c.id == record_id).returning(table.c.id))
        return Response(status_code=204)


def make_crud_router(dependency):
    router = APIRouter(prefix="/api")
    resources = {
        "roles": (RoleCreate, {"role_name": str, "is_system": bool}),
        "user_roles": (UserRoleCreate, {"user_id": Id, "role_id": Id}),
        "distances": (DistanceCreate, {"event_id": Id, "name": str}),
        "payments": (PaymentCreate, {
            "registration_id": Id, "event_id": Id, "user_id": Id, "distance_id": Id,
            "payment_status": PaymentStatus, "payment_method": str,
        }),
        "results": (ResultCreate, {"registration_id": Id, "disqualified": bool}),
        "checkpoints": (CheckpointCreate, {"distance_id": Id, "order_number": int}),
        "checkpoint_results": (CheckpointResultCreate, {"checkpoint_id": Id, "registration_id": Id, "is_valid": bool}),
        "volunteers": (VolunteerCreate, {"event_id": Id, "full_name": str, "role": str}),
        "audit_log": (AuditLogCreate, {"table_name": str, "record_id": Id, "operation": AuditOperation, "changed_by": Id}),
        "load_runs": (LoadRunCreate, {"status": LoadStatus}),
        "load_errors": (LoadErrorCreate, {"run_id": Id, "stage": str, "sqlstate": str}),
    }
    for name, (schema, filters) in resources.items():
        add_resource(router, dependency, name, schema, filters)
    return router
