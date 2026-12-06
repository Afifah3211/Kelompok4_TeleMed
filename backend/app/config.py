import re
import logging
from pydantic_settings import BaseSettings, SettingsConfigDict
from pydantic import field_validator

logger = logging.getLogger(__name__)


class Settings(BaseSettings):
    PGHOST: str = "db"
    PGPORT: int = 5432
    PGUSER: str = "telemed_admin"
    PGPASSWORD: str
    PGDATABASE: str = "telemed"
    PG_POOL_MAX: int = 10

    JWT_SECRET: str
    JWT_EXPIRES: str = "8h"
    CORS_ORIGIN: str = "http://localhost:8080"
    SEED_PASSWORD: str
    APP_ENV: str = "production"

    # --- MinIO / File Storage (CDN lokal) ---
    MINIO_ENDPOINT: str = "minio:9000"
    MINIO_ACCESS_KEY: str
    MINIO_SECRET_KEY: str
    MINIO_BUCKET: str = "telemed-files"
    MINIO_USE_SSL: bool = False

    model_config = SettingsConfigDict(
        env_file=".env",
        env_file_encoding="utf-8",
        extra="ignore"
    )

    @field_validator("JWT_SECRET")
    @classmethod
    def validate_jwt_secret(cls, v: str) -> str:
        if not v or len(v.strip()) < 32 or v.strip().startswith("REPLACE_WITH_"):
            raise ValueError("JWT_SECRET wajib berupa nilai acak minimal 32 karakter, bukan placeholder")
        return v.strip()

    @field_validator("PGPASSWORD", "SEED_PASSWORD", "MINIO_SECRET_KEY")
    @classmethod
    def reject_secret_placeholders(cls, value: str) -> str:
        if not value or value.strip().startswith("REPLACE_WITH_"):
            raise ValueError("Nilai rahasia wajib diisi dengan nilai milik sendiri, bukan placeholder")
        return value

    @property
    def jwt_expires_seconds(self) -> int:
        s = self.JWT_EXPIRES.strip().lower()
        m = re.match(r"^(\d+)([smhd])?$", s)
        if not m:
            return 8 * 3600
        val = int(m.group(1))
        unit = m.group(2)
        if unit == "s":
            return val
        elif unit == "m":
            return val * 60
        elif unit == "h":
            return val * 3600
        elif unit == "d":
            return val * 86400
        return val


settings = Settings()
