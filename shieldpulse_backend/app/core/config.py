"""Environment-driven application configuration.

Zero hardcoded secrets: JWT_SECRET_KEY and DATABASE_URL must come from
environment variables or a local .env file (never committed).
"""

from functools import lru_cache
from typing import List

from pydantic import Field, field_validator
from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    """Runtime settings loaded from environment variables / .env."""

    model_config = SettingsConfigDict(
        env_file=".env",
        env_file_encoding="utf-8",
        case_sensitive=False,
        extra="ignore",
    )

    app_name: str = Field(default="ShieldPulse Core API")
    app_env: str = Field(default="development")
    debug: bool = Field(default=False)
    api_v1_prefix: str = Field(default="/api/v1")

    database_url: str = Field(
        ...,
        description="SQLAlchemy database URL (PostgreSQL in production).",
    )

    jwt_secret_key: str = Field(
        ...,
        min_length=32,
        description="Secret key for signing JWT access tokens (min 32 chars).",
    )
    jwt_algorithm: str = Field(default="HS256")
    access_token_expire_minutes: int = Field(default=60 * 24 * 7, ge=5, le=60 * 24 * 30)

    cors_origins: str = Field(default="")

    @field_validator("jwt_secret_key")
    @classmethod
    def validate_jwt_secret(cls, value: str) -> str:
        stripped = value.strip()
        if len(stripped) < 32:
            raise ValueError("JWT_SECRET_KEY must be at least 32 characters long.")
        if stripped.startswith("REPLACE_WITH") or stripped.startswith("CHANGE_ME"):
            raise ValueError(
                "JWT_SECRET_KEY is still set to a placeholder value. "
                "Generate a strong random secret in .env."
            )
        return stripped

    @property
    def cors_origin_list(self) -> List[str]:
        if not self.cors_origins.strip():
            return []
        return [origin.strip() for origin in self.cors_origins.split(",") if origin.strip()]


@lru_cache(maxsize=1)
def get_settings() -> Settings:
    """Return cached application settings."""
    return Settings()
