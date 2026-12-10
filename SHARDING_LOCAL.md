# Local shard demonstration

The local demo runs three separate PostgreSQL containers and a small router on
127.0.0.1:8081. It uses a synthetic patient_records table and does not change
the clinical tables in the main TeleMed database.

Start it with:

    docker compose --profile architecture-demo up -d --build shard-router

Run the automatic scale-out, hash-routing, read-back, and scale-in demonstration:

    .\scripts\test_sharding.ps1

The router assigns records with (patient_id - 1) % active_shards. It adds a
shard when the average exceeds three records per active shard. It removes a
shard when the total count falls below the one-record-per-remaining-shard
threshold. Each change rebalances records before updating the active topology.
The topology and ID counter persist in a local Docker volume. The demo script
resets only its synthetic `patient_records` tables before each run, so it can be
repeated safely without touching TeleMed's clinical database or Docker volumes.

This is a single-host sharding exercise. It does not shard the application's
existing clinical tables, and the three shard containers are not replicas on
another physical server. Cross-host shard replication still requires the
second host and a tested replication/recovery procedure.
