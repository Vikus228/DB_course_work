import os

from sqlalchemy import create_engine
from sqlalchemy.orm import sessionmaker


def _env(name: str, default: str | None = None) -> str:
    v = os.getenv(name, default)
    if v is None or v == "":
        raise RuntimeError(f"Missing required env var: {name}")
    return v


def make_db_url() -> str:
    user = _env("DB_USER")
    password = _env("DB_PASSWORD")
    host = _env("DB_HOST")
    port = _env("DB_PORT", "5432")
    db = _env("DB_NAME")
    return f"postgresql+psycopg://{user}:{password}@{host}:{port}/{db}"


engine = create_engine(make_db_url(), pool_pre_ping=True)
SessionLocal = sessionmaker(bind=engine, autoflush=False, autocommit=False)


