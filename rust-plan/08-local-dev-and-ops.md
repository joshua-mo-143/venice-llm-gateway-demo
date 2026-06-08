# 08: Local Development And Operations

## Docker Compose

Local Compose should include:

- `gateway`
- `postgres`

Postgres defaults:

```text
POSTGRES_DB=llm_gateway_venice
POSTGRES_USER=llm_gateway
POSTGRES_PASSWORD=llm_gateway
```

Gateway environment:

```text
DATABASE_URL=postgres://llm_gateway:llm_gateway@postgres:5432/llm_gateway_venice
ADMIN_BOOTSTRAP_TOKEN=local-dev-admin-token
RUST_LOG=info
```

Support seeding the upstream Venice key pool from `VENICE_API_KEYS` for local development, but do not use `VENICE_API_KEYS` as the runtime selection mechanism.

## Database Operations

Postgres is a production dependency.

Rules:

- Use checked-in migrations for every schema change.
- Run migrations explicitly during deploy or through a documented release command.
- Do not run uncontrolled migrations as a side effect of serving traffic.
- Prefer backwards-compatible expand, deploy, backfill, contract changes.
- Document rollback strategy for each non-trivial migration.
- Configure pool and query behavior through typed defaults with deployment overrides.
- Readiness fails when Postgres is unreachable or required migrations are missing.
- Liveness does not fail solely because Postgres is temporarily unavailable.
- Add backup and restore expectations before production launch.
- Add retention policies for usage events, admin audit events, model catalog snapshots, compatibility fixtures, traces, and logs.
- Avoid storing prompt or completion text in database rows by default.

## Database Tests

Test:

- startup without Postgres
- lost Postgres connection
- slow queries
- pool acquisition timeout
- migration mismatch
- repository behavior against Docker Compose Postgres
- degraded Postgres during auth/policy lookup fails closed
- degraded Postgres during usage writes does not leak prompt data or panic the request path

## Container Requirements

- non-root runtime user
- read-only filesystem where practical
- health check against `/healthz`
- readiness check against `/readyz`
- graceful shutdown on `SIGTERM`
- configurable port

## Runtime Platform

- run one logical stateless gateway service, replicated horizontally behind a load balancer
- keep downstream key metadata, policy, quota, and usage state in the shared gateway store
- keep upstream Venice key-pool records in the shared gateway store
- use encrypted secrets or secret-manager references for upstream keys
- use shared rate-limit state when more than one replica is active

## CI And Release

CI should run:

- `cargo fmt --check`
- `cargo clippy --all-targets --all-features -- -D warnings`
- `cargo test --all-targets --all-features`
- dependency audit
- container build

Release artifacts:

- versioned container image
- software bill of materials
- changelog
- deployment manifest examples

## Production Operations

Add before production:

- OTLP trace export
- OTLP metric export derived from spans/events
- optional Prometheus `/metrics` if scraping is required
- database backup and restore documentation
- migration runbook and rollback notes
- retention policy commands or documented jobs
- dependency audit and container scanning
- live smoke test opt-in
