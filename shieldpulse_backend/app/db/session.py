"""SQLAlchemy engine, session factory, and declarative base."""

from collections.abc import Generator
from typing import Any, Dict

from sqlalchemy import Engine, create_engine, event, inspect, text
from sqlalchemy.orm import DeclarativeBase, Session, sessionmaker
from sqlalchemy.pool import NullPool

from app.core.config import get_settings


class Base(DeclarativeBase):
    """Shared declarative base for all SQLAlchemy models."""


def _configure_sqlite_connection(dbapi_connection: Any, _connection_record: Any) -> None:
    """Enforce SQLite foreign keys on every connection (SP-006) plus WAL/speed tuning."""
    cursor = dbapi_connection.cursor()
    try:
        # SP-006: Mandatory foreign-key constraint & ON DELETE CASCADE enforcement.
        cursor.execute("PRAGMA foreign_keys=ON")
        # Concurrency & throughput tuning for WAL mode:
        # synchronous=NORMAL is crash-safe under WAL and cuts write latency ~5-10x.
        cursor.execute("PRAGMA journal_mode=WAL")
        cursor.execute("PRAGMA synchronous=NORMAL")
        cursor.execute("PRAGMA busy_timeout=15000")
        cursor.execute("PRAGMA temp_store=MEMORY")
        cursor.execute("PRAGMA cache_size=-16000")
    finally:
        cursor.close()


def _normalize_database_url(database_url: str) -> str:
    """Ensure Neon/Render postgres:// URLs use the installed psycopg v3 driver."""
    if database_url.startswith("postgres://"):
        return "postgresql+psycopg://" + database_url[len("postgres://") :]
    if database_url.startswith("postgresql://"):
        return "postgresql+psycopg://" + database_url[len("postgresql://") :]
    return database_url


def build_engine(database_url: str) -> Engine:
    """Create a SQLAlchemy engine tuned for PostgreSQL or SQLite."""
    normalized_url = _normalize_database_url(database_url)
    connect_args: Dict[str, Any] = {}
    engine_kwargs: Dict[str, Any] = {"pool_pre_ping": True}

    is_sqlite = normalized_url.startswith("sqlite")
    if is_sqlite:
        connect_args["check_same_thread"] = False
        connect_args["timeout"] = 15.0
        # Avoid QueuePool's 15-connection 30s stall on file-based SQLite bursts.
        if ":memory:" not in normalized_url:
            engine_kwargs["poolclass"] = NullPool
    else:
        engine_kwargs["pool_size"] = 10
        engine_kwargs["max_overflow"] = 20
        engine_kwargs["pool_recycle"] = 240

    engine = create_engine(
        normalized_url,
        connect_args=connect_args,
        **engine_kwargs,
    )
    if is_sqlite:
        event.listen(engine, "connect", _configure_sqlite_connection)
    return engine


_engine: Engine | None = None
_session_factory: sessionmaker[Session] | None = None


def get_engine() -> Engine:
    """Lazily initialize and return the SQLAlchemy engine."""
    global _engine
    if _engine is None:
        settings = get_settings()
        _engine = build_engine(settings.database_url)
    return _engine


def get_session_factory() -> sessionmaker[Session]:
    """Lazily initialize and return the session factory."""
    global _session_factory
    if _session_factory is None:
        _session_factory = sessionmaker(
            autocommit=False,
            autoflush=False,
            bind=get_engine(),
        )
    return _session_factory


def init_db() -> None:
    """Create all database tables and apply safe Phase 2 column upgrades."""
    # Ensure all models are imported before creating tables.
    from app.models import circle, device, location, safety, user, zone  # noqa: F401

    engine = get_engine()
    Base.metadata.create_all(bind=engine)

    # Non-destructive upgrade for existing local databases lacking newer columns.
    inspector = inspect(engine)
    tables = set(inspector.get_table_names())
    if "users" in tables:
        user_columns = {col["name"] for col in inspector.get_columns("users")}
        if "public_key_b64" not in user_columns:
            with engine.begin() as conn:
                conn.execute(text("ALTER TABLE users ADD COLUMN public_key_b64 TEXT"))

    # QP-ADV-002 non-destructive upgrade: durable key_rotation_required flag on circles.
    if "circles" in tables:
        circle_columns = {col["name"] for col in inspector.get_columns("circles")}
        if "key_rotation_required" not in circle_columns:
            with engine.begin() as conn:
                conn.execute(
                    text(
                        "ALTER TABLE circles ADD COLUMN key_rotation_required BOOLEAN NOT NULL DEFAULT FALSE"
                    )
                )

    # SP-002 non-destructive upgrade: add client_event_id deduplication column to safety_events.
    if "safety_events" in tables:
        safety_columns = {col["name"] for col in inspector.get_columns("safety_events")}
        if "client_event_id" not in safety_columns:
            with engine.begin() as conn:
                conn.execute(
                    text("ALTER TABLE safety_events ADD COLUMN client_event_id VARCHAR(64)")
                )
        with engine.begin() as conn:
            conn.execute(
                text(
                    "CREATE UNIQUE INDEX IF NOT EXISTS uq_safety_events_user_client_event_id "
                    "ON safety_events (user_id, client_event_id)"
                )
            )

    # SP-008 non-destructive upgrade: add client_event_id idempotency column to encrypted_circle_alerts.
    if "encrypted_circle_alerts" in tables:
        alert_columns = {
            col["name"] for col in inspector.get_columns("encrypted_circle_alerts")
        }
        if "client_event_id" not in alert_columns:
            with engine.begin() as conn:
                conn.execute(
                    text(
                        "ALTER TABLE encrypted_circle_alerts ADD COLUMN client_event_id VARCHAR(64)"
                    )
                )
        with engine.begin() as conn:
            conn.execute(
                text(
                    "CREATE UNIQUE INDEX IF NOT EXISTS uq_encrypted_alerts_sender_client_event_id "
                    "ON encrypted_circle_alerts (sender_user_id, client_event_id)"
                )
            )


def get_db() -> Generator[Session, None, None]:
    """FastAPI dependency yielding a scoped database session."""
    db = get_session_factory()()
    try:
        yield db
    finally:
        db.close()
