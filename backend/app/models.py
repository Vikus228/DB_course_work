from sqlalchemy import BigInteger, Boolean, Column, Date, DateTime, ForeignKey, Integer, Numeric, Text, Time, text
from sqlalchemy.dialects.postgresql import JSONB
from sqlalchemy.orm import declarative_base


Base = declarative_base()


class User(Base):
    __tablename__ = "users"

    id = Column(BigInteger, primary_key=True)
    email = Column(Text, nullable=False, unique=True)
    password_hash = Column(Text, nullable=False)
    full_name = Column(Text, nullable=False)
    birth_date = Column(Date)
    gender = Column(Text)
    phone = Column(Text)
    # В БД: created_at TIMESTAMPTZ NOT NULL DEFAULT now()
    created_at = Column(DateTime(timezone=True), nullable=False, server_default=text("now()"))
    # В БД: is_active BOOLEAN NOT NULL DEFAULT TRUE
    is_active = Column(Boolean, nullable=False, server_default=text("true"))


class Event(Base):
    __tablename__ = "events"

    id = Column(BigInteger, primary_key=True)
    name = Column(Text, nullable=False)
    event_date = Column(Date, nullable=False)
    location = Column(Text, nullable=False)
    description = Column(Text)
    status = Column(Text, nullable=False)
    created_by = Column(BigInteger, ForeignKey("users.id"))
    # В БД: created_at TIMESTAMPTZ NOT NULL DEFAULT now()
    created_at = Column(DateTime(timezone=True), nullable=False, server_default=text("now()"))


class Distance(Base):
    __tablename__ = "distances"

    id = Column(BigInteger, primary_key=True)
    event_id = Column(BigInteger, ForeignKey("events.id", ondelete="CASCADE"), nullable=False)
    name = Column(Text, nullable=False)
    length_km = Column(Numeric(6, 2), nullable=False)
    age_limit = Column(Integer, nullable=False, server_default=text("0"))
    max_participants = Column(Integer)
    start_time = Column(Time, nullable=False)


class Registration(Base):
    __tablename__ = "registrations"

    id = Column(BigInteger, primary_key=True)
    user_id = Column(BigInteger, ForeignKey("users.id", ondelete="CASCADE"), nullable=False)
    event_id = Column(BigInteger, ForeignKey("events.id", ondelete="CASCADE"), nullable=False)
    distance_id = Column(BigInteger, ForeignKey("distances.id", ondelete="CASCADE"), nullable=False)
    # В БД: registration_date TIMESTAMPTZ NOT NULL DEFAULT now()
    registration_date = Column(DateTime(timezone=True), nullable=False, server_default=text("now()"))
    status = Column(Text, nullable=False)
    bib_number = Column(Integer, nullable=False, unique=True)
    # В БД: medical_approved BOOLEAN NOT NULL DEFAULT FALSE
    medical_approved = Column(Boolean, nullable=False, server_default=text("false"))


# Для batch-import логирования (таблицы уже есть в schema.sql)
class LoadRun(Base):
    __tablename__ = "load_runs"

    id = Column(BigInteger, primary_key=True)
    # В БД: started_at TIMESTAMPTZ NOT NULL DEFAULT now()
    started_at = Column(DateTime(timezone=True), nullable=False, server_default=text("now()"))
    finished_at = Column(DateTime(timezone=True))
    status = Column(Text, nullable=False)
    parameters = Column(JSONB, nullable=False)
    note = Column(Text)


class LoadError(Base):
    __tablename__ = "load_errors"

    id = Column(BigInteger, primary_key=True)
    run_id = Column(BigInteger, ForeignKey("load_runs.id", ondelete="CASCADE"), nullable=False)
    stage = Column(Text, nullable=False)
    batch_no = Column(Integer)
    batch_from = Column(Integer)
    batch_to = Column(Integer)
    sqlstate = Column(Text)
    message = Column(Text)
    detail = Column(Text)
    hint = Column(Text)
    context = Column(Text)
    # В БД: created_at TIMESTAMPTZ NOT NULL DEFAULT now()
    created_at = Column(DateTime(timezone=True), nullable=False, server_default=text("now()"))


