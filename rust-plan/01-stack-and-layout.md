# 01: Rust Stack And Layout

## Crate Choices

Use these crates unless implementation evidence suggests a better fit:

- Web framework: `axum`
- Async runtime: `tokio`
- Middleware: `tower`, `tower-http`
- HTTP client: `reqwest`
- Serialization: `serde`, `serde_json`
- Postgres: `sqlx` with `runtime-tokio-rustls`, `postgres`, `uuid`, `chrono`, and `json`
- Migrations: `sqlx::migrate!` or `sqlx-cli`
- Errors: `thiserror`; use `anyhow` only at process boundaries
- Observability: `tracing`, `tracing-subscriber`, `tower-http::trace`, `tracing-opentelemetry`
- OpenTelemetry export: `opentelemetry`, `opentelemetry_sdk`, `opentelemetry-otlp`
- IDs: `uuid`
- Time: `chrono` for `sqlx` compatibility with Postgres `timestamptz`
- Secrets and hashing: `argon2`, `rand`, `subtle`, `secrecy`
- CLI: `clap`
- Test helpers: `wiremock` or `httpmock`; `testcontainers` if needed for Postgres tests

Pin `rust-version` in `Cargo.toml` once the first dependency set is chosen.

## Proposed Layout

```text
src/
  bin/
    gateway.rs
    gateway-admin.rs
  lib.rs
  app.rs
  settings.rs
  state.rs
  error.rs
  http/
    mod.rs
    routes.rs
    extractors.rs
    responses.rs
    health.rs
    chat.rs
    models.rs
  admin/
    mod.rs
    keys.rs
    roles.rs
    audit.rs
    venice_keys.rs
  auth/
    mod.rs
    api_keys.rs
    hashing.rs
  policy/
    mod.rs
    models.rs
    venice_extensions.rs
  venice/
    mod.rs
    client.rs
    types.rs
    streaming.rs
    key_pool.rs
    errors.rs
  store/
    mod.rs
    postgres.rs
    api_keys.rs
    admin_users.rs
    admin_audit.rs
    venice_keys.rs
    usage.rs
    models.rs
  secrets/
    mod.rs
    envelope.rs
    secret_ref.rs
  cache/
    mod.rs
    model_catalog.rs
    key_policy.rs
    response_cache.rs
  limits/
    mod.rs
    rate_limit.rs
    concurrency.rs
  observability/
    mod.rs
    tracing.rs
    otel.rs
    fields.rs
  openai/
    mod.rs
    chat.rs
    models.rs
    errors.rs
migrations/
docker-compose.yml
Dockerfile
```

`src/bin/gateway.rs` starts the service. `src/bin/gateway-admin.rs` provides local/admin operations until the admin HTTP/CLI choice is final.

## Structure Rules

- Keep Axum handlers thin.
- Put business logic in services, repositories, clients, and policy modules.
- Keep admin logic separate from public OpenAI-compatible routes.
- Keep Venice-specific behavior inside the Venice adapter.
- Do not add provider abstractions for non-Venice upstreams.
