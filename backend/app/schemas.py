from datetime import date, datetime, time
from decimal import Decimal
from typing import Literal

from pydantic import BaseModel, Field


# =========
# USERS
# =========
class UserBase(BaseModel):
    email: str = Field(min_length=3)
    full_name: str
    birth_date: date | None = None
    gender: Literal["male", "female", "other"] | None = None
    phone: str | None = None
    is_active: bool = True


class UserCreate(UserBase):
    password_hash: str = Field(min_length=1)


class UserUpdate(BaseModel):
    email: str | None = None
    password_hash: str | None = None
    full_name: str | None = None
    birth_date: date | None = None
    gender: Literal["male", "female", "other"] | None = None
    phone: str | None = None
    is_active: bool | None = None


class UserOut(UserBase):
    id: int
    created_at: datetime | None = None

    class Config:
        from_attributes = True


# =========
# EVENTS
# =========
class EventBase(BaseModel):
    name: str
    event_date: date
    location: str
    description: str | None = None
    status: Literal["planned", "open", "closed", "finished"] = "planned"
    created_by: int | None = None


class EventCreate(EventBase):
    pass


class EventUpdate(BaseModel):
    name: str | None = None
    event_date: date | None = None
    location: str | None = None
    description: str | None = None
    status: Literal["planned", "open", "closed", "finished"] | None = None
    created_by: int | None = None


class EventOut(EventBase):
    id: int
    created_at: datetime | None = None

    class Config:
        from_attributes = True


# =========
# REGISTRATIONS
# =========
class RegistrationBase(BaseModel):
    user_id: int
    event_id: int
    distance_id: int
    status: Literal["pending", "confirmed", "cancelled"] = "pending"
    bib_number: int
    medical_approved: bool = False


class RegistrationCreate(RegistrationBase):
    registration_date: datetime | None = None


class RegistrationFromForm(BaseModel):
    event_id: int = Field(gt=0)
    distance_id: int = Field(gt=0)
    first_name: str = Field(min_length=1, max_length=80)
    last_name: str = Field(min_length=1, max_length=80)
    email: str = Field(min_length=3, max_length=254, pattern=r"^[^@\s]+@[^@\s]+\.[^@\s]+$")

    class Config:
        str_strip_whitespace = True


class RegistrationUpdate(BaseModel):
    status: Literal["pending", "confirmed", "cancelled"] | None = None
    medical_approved: bool | None = None


class RegistrationOut(RegistrationBase):
    id: int
    registration_date: datetime | None = None

    class Config:
        from_attributes = True


# =========
# BATCH IMPORT
# =========
class BatchImportRequest(BaseModel):
    registrations: list[RegistrationCreate]



class DistanceOut(BaseModel):
    id: int
    name: str
    length_km: Decimal
    start_time: time

    class Config:
        from_attributes = True
