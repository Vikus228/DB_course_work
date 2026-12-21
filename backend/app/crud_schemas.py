from datetime import datetime, time, timedelta
from decimal import Decimal
from typing import Annotated, Literal

from pydantic import BaseModel, ConfigDict, Field, JsonValue


Id = Annotated[int, Field(gt=0, le=9223372036854775807)]
PositiveInt = Annotated[int, Field(gt=0, le=2147483647)]
NonnegativeInt = Annotated[int, Field(ge=0, le=2147483647)]
Name = Annotated[str, Field(min_length=1)]
PaymentStatus = Literal["paid", "failed", "refunded"]
LoadStatus = Literal["running", "success", "partial", "failed"]
AuditOperation = Literal["INSERT", "UPDATE", "DELETE"]


class RecordInput(BaseModel):
    model_config = ConfigDict(extra="forbid", str_strip_whitespace=True)


class RoleCreate(RecordInput):
    role_name: Name
    description: str | None = None
    created_at: datetime = None
    is_system: bool = False


class UserRoleCreate(RecordInput):
    user_id: Id
    role_id: Id
    assigned_at: datetime = None
    assigned_by: Id | None = None


class DistanceCreate(RecordInput):
    event_id: Id
    name: Name
    length_km: Decimal = Field(gt=0, max_digits=6, decimal_places=2)
    age_limit: NonnegativeInt = 0
    max_participants: PositiveInt | None = None
    start_time: time


class PaymentCreate(RecordInput):
    registration_id: Id
    amount: Decimal = Field(ge=0, max_digits=10, decimal_places=2)
    payment_date: datetime = None
    payment_method: Name
    payment_status: PaymentStatus
    transaction_id: Name


class ResultCreate(RecordInput):
    registration_id: Id
    finish_time: timedelta | None = None
    place_overall: PositiveInt | None = None
    place_gender: PositiveInt | None = None
    disqualified: bool = False
    recorded_at: datetime = None


class CheckpointCreate(RecordInput):
    distance_id: Id
    name: Name
    km_mark: Decimal = Field(ge=0, max_digits=6, decimal_places=2)
    time_limit: timedelta | None = None
    order_number: PositiveInt


class CheckpointResultCreate(RecordInput):
    checkpoint_id: Id
    registration_id: Id
    pass_time: timedelta | None = None
    created_at: datetime = None
    is_valid: bool = True


class VolunteerCreate(RecordInput):
    full_name: Name
    phone: str | None = None
    role: Name
    event_id: Id | None = None
    assigned_at: datetime = None


class AuditLogCreate(RecordInput):
    table_name: Name
    operation: AuditOperation
    record_id: Id | None = None
    old_data: JsonValue = None
    new_data: JsonValue = None
    changed_at: datetime = None
    changed_by: Id | None = None


class LoadRunCreate(RecordInput):
    started_at: datetime = None
    finished_at: datetime | None = None
    status: LoadStatus
    parameters: JsonValue = Field(default_factory=dict)
    note: str | None = None


class LoadErrorCreate(RecordInput):
    run_id: Id
    stage: Name
    batch_no: NonnegativeInt | None = None
    batch_from: NonnegativeInt | None = None
    batch_to: NonnegativeInt | None = None
    sqlstate: str | None = None
    message: str | None = None
    detail: str | None = None
    hint: str | None = None
    context: str | None = None
    created_at: datetime = None
