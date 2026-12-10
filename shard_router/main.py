"""Local patient-data sharding demonstration for the UAS architecture."""

import json
import os
import tempfile
import threading
import time
from contextlib import asynccontextmanager
from pathlib import Path
from typing import Optional

import psycopg
from fastapi import FastAPI, HTTPException
from pydantic import BaseModel, Field


SHARD_HOSTS = [host.strip() for host in os.getenv("SHARD_HOSTS", "shard1,shard2,shard3").split(",") if host.strip()]
DB_NAME = os.getenv("SHARD_DB_NAME", "shards")
DB_USER = os.getenv("SHARD_DB_USER", "shard_user")
DB_PASSWORD = os.environ["SHARD_DB_PASSWORD"]
STATE_PATH = Path(os.getenv("SHARD_STATE_PATH", "/data/sharding.json"))
SCALE_OUT_RECORDS_PER_SHARD = max(1, int(os.getenv("SCALE_OUT_RECORDS_PER_SHARD", "3")))
SCALE_IN_RECORDS_PER_SHARD = max(0, int(os.getenv("SCALE_IN_RECORDS_PER_SHARD", "1")))
STATE_LOCK = threading.RLock()
state: dict[str, int] = {"active_shards": 1, "next_patient_id": 1}


class PatientRecord(BaseModel):
    patient_id: Optional[int] = Field(default=None, ge=1)
    full_name: str = Field(min_length=1, max_length=150)
    notes: str = Field(default="", max_length=2000)


def connect(host: str):
    return psycopg.connect(
        host=host,
        dbname=DB_NAME,
        user=DB_USER,
        password=DB_PASSWORD,
        connect_timeout=3,
    )


def save_state() -> None:
    STATE_PATH.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile("w", encoding="utf-8", dir=STATE_PATH.parent, delete=False) as handle:
        json.dump(state, handle)
        temp_path = handle.name
    os.replace(temp_path, STATE_PATH)


def load_state() -> None:
    global state
    if STATE_PATH.exists():
        with STATE_PATH.open(encoding="utf-8") as handle:
            stored = json.load(handle)
        state["active_shards"] = min(len(SHARD_HOSTS), max(1, int(stored.get("active_shards", 1))))
        state["next_patient_id"] = max(1, int(stored.get("next_patient_id", 1)))

    max_id = 0
    for host in SHARD_HOSTS:
        with connect(host) as conn:
            conn.execute(
                """
                CREATE TABLE IF NOT EXISTS patient_records (
                    patient_id BIGINT PRIMARY KEY,
                    full_name TEXT NOT NULL,
                    notes TEXT NOT NULL DEFAULT '',
                    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
                )
                """
            )
            row = conn.execute("SELECT COALESCE(MAX(patient_id), 0) AS max_id FROM patient_records").fetchone()
            max_id = max(max_id, int(row[0]))
    state["next_patient_id"] = max(state["next_patient_id"], max_id + 1)
    save_state()


def wait_for_shards() -> None:
    deadline = time.monotonic() + 120
    last_error: Optional[Exception] = None
    while time.monotonic() < deadline:
        try:
            load_state()
            return
        except Exception as exc:  # startup retries while Compose brings up all shard databases
            last_error = exc
            time.sleep(2)
    raise RuntimeError(f"Shard databases did not become ready: {last_error}")


def rows_on(host: str) -> list[tuple[int, str, str]]:
    with connect(host) as conn:
        rows = conn.execute(
            "SELECT patient_id, full_name, notes FROM patient_records ORDER BY patient_id"
        ).fetchall()
    return [(int(row[0]), str(row[1]), str(row[2])) for row in rows]


def all_rows() -> list[tuple[int, str, str]]:
    combined: dict[int, tuple[int, str, str]] = {}
    for host in SHARD_HOSTS:
        for row in rows_on(host):
            combined[row[0]] = row
    return list(combined.values())


def shard_index(patient_id: int, shard_count: Optional[int] = None) -> int:
    count = shard_count if shard_count is not None else state["active_shards"]
    return (patient_id - 1) % count


def rebalance(new_count: int) -> None:
    """Move rows to hash(patient_id) % new_count, then persist the new topology."""
    new_count = min(len(SHARD_HOSTS), max(1, new_count))
    current_rows = all_rows()

    for patient_id, full_name, notes in current_rows:
        target_host = SHARD_HOSTS[shard_index(patient_id, new_count)]
        with connect(target_host) as conn:
            conn.execute(
                """
                INSERT INTO patient_records (patient_id, full_name, notes)
                VALUES (%s, %s, %s)
                ON CONFLICT (patient_id) DO UPDATE
                SET full_name = EXCLUDED.full_name,
                    notes = EXCLUDED.notes,
                    updated_at = NOW()
                """,
                (patient_id, full_name, notes),
            )

    state["active_shards"] = new_count
    save_state()

    for index, host in enumerate(SHARD_HOSTS):
        kept = {row[0] for row in current_rows if shard_index(row[0], new_count) == index}
        with connect(host) as conn:
            if kept:
                conn.execute("DELETE FROM patient_records WHERE NOT (patient_id = ANY(%s))", (list(kept),))
            else:
                conn.execute("DELETE FROM patient_records")


def maybe_resize(total_records: Optional[int] = None) -> None:
    with STATE_LOCK:
        count = total_records if total_records is not None else len(all_rows())
        active = state["active_shards"]
        while active < len(SHARD_HOSTS) and count > active * SCALE_OUT_RECORDS_PER_SHARD:
            active += 1
            rebalance(active)
        # Keep scale-in data-preserving: rebalance() relocates rows before
        # changing the active shard count. The lower threshold adds hysteresis
        # so a shard is not removed immediately at the scale-out boundary.
        while active > 1 and count <= (active - 1) * SCALE_IN_RECORDS_PER_SHARD:
            active -= 1
            rebalance(active)


def shard_counts() -> list[int]:
    counts = []
    for host in SHARD_HOSTS:
        with connect(host) as conn:
            row = conn.execute("SELECT COUNT(*) FROM patient_records").fetchone()
        counts.append(int(row[0]))
    return counts


@asynccontextmanager
async def lifespan(_: FastAPI):
    wait_for_shards()
    yield


app = FastAPI(title="TeleMed Patient Shard Router Demo", lifespan=lifespan)


@app.get("/health")
def health():
    return {"status": "ok", "active_shards": state["active_shards"]}


@app.get("/shards")
def get_shards():
    counts = shard_counts()
    active_count = state["active_shards"]
    return {
        "active_shards": active_count,
        "maximum_shards": len(SHARD_HOSTS),
        "scale_out_records_per_shard": SCALE_OUT_RECORDS_PER_SHARD,
        "scale_in_records_per_shard": SCALE_IN_RECORDS_PER_SHARD,
        "total_records": sum(counts),
        "nodes": [
            {"node": host, "active": index < active_count, "records": count}
            for index, (host, count) in enumerate(zip(SHARD_HOSTS, counts))
        ],
    }


@app.post("/reset")
def reset_demo():
    """Clear only synthetic rows in this isolated shard-demo database."""
    with STATE_LOCK:
        for host in SHARD_HOSTS:
            with connect(host) as conn:
                conn.execute("DELETE FROM patient_records")
        state["active_shards"] = 1
        state["next_patient_id"] = 1
        save_state()
    return {"reset": True, "active_shards": 1, "total_records": 0}


@app.post("/patients")
def create_patient(record: PatientRecord):
    with STATE_LOCK:
        patient_id = record.patient_id or state["next_patient_id"]
        host = SHARD_HOSTS[shard_index(patient_id)]
        try:
            with connect(host) as conn:
                conn.execute(
                    """
                    INSERT INTO patient_records (patient_id, full_name, notes)
                    VALUES (%s, %s, %s)
                    """,
                    (patient_id, record.full_name, record.notes),
                )
        except psycopg.errors.UniqueViolation as exc:
            raise HTTPException(status_code=409, detail="patient_id sudah terdaftar") from exc

        state["next_patient_id"] = max(state["next_patient_id"], patient_id + 1)
        save_state()
        total = len(all_rows())
        maybe_resize(total)
        destination = SHARD_HOSTS[shard_index(patient_id)]
        return {
            "patient_id": patient_id,
            "shard": destination,
            "active_shards": state["active_shards"],
            "total_records": total,
        }


@app.get("/patients/{patient_id}")
def read_patient(patient_id: int):
    host = SHARD_HOSTS[shard_index(patient_id)]
    with connect(host) as conn:
        row = conn.execute(
            "SELECT patient_id, full_name, notes, updated_at FROM patient_records WHERE patient_id = %s",
            (patient_id,),
        ).fetchone()
    if not row:
        raise HTTPException(status_code=404, detail="Data pasien tidak ditemukan")
    return {
        "patient_id": int(row[0]),
        "full_name": row[1],
        "notes": row[2],
        "updated_at": row[3],
        "shard": host,
    }


@app.delete("/patients/{patient_id}")
def delete_patient(patient_id: int):
    with STATE_LOCK:
        host = SHARD_HOSTS[shard_index(patient_id)]
        with connect(host) as conn:
            result = conn.execute("DELETE FROM patient_records WHERE patient_id = %s", (patient_id,))
        if result.rowcount == 0:
            raise HTTPException(status_code=404, detail="Data pasien tidak ditemukan")
        total = len(all_rows())
        maybe_resize(total)
        return {"deleted": patient_id, "active_shards": state["active_shards"], "total_records": total}
