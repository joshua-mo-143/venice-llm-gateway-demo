# 09: Milestones

Use `TODOS.md` as the actionable checklist. This file gives the milestone narrative.

## Milestone 0: Foundation

Implement:

- `src/bin/gateway.rs`
- `src/lib.rs`
- `settings`
- `app`
- `state`
- `observability`
- `http::health`
- Postgres pool setup
- migration runner or migration command
- `docker-compose.yml`

Routes:

- `GET /healthz`
- `GET /readyz`

Acceptance:

- service boots
- health returns `200`
- readiness fails without database
- readiness fails when migrations are missing
- Docker Compose starts Postgres and gateway

## Milestone 0.5: Venice Wire Compatibility Spike

Implement a gated command:

```text
cargo run --bin gateway-admin -- venice-spike
```

The command should:

- read upstream keys from `VENICE_API_KEYS` or the key-pool table
- call `/models?type=text`
- call `/chat/completions` non-streaming
- call `/chat/completions` streaming
- save sanitized raw fixtures under `fixtures/venice/`

Do not commit secrets or prompt-sensitive data.

## Milestone 1: Thin Chat Proxy

Implement:

- OpenAI chat request/response structs
- `VeniceClient::chat_completion`
- upstream key-pool repository
- simple upstream key selector
- upstream secret resolution
- `POST /v1/chat/completions` non-streaming
- error mapping
- usage metadata write without prompt/response text

Tests:

- mock Venice success
- upstream timeout
- upstream `429`
- upstream `503`
- malformed upstream JSON
- upstream key secret resolution never exposes plaintext in errors

## Milestone 2: Auth, Admin, And Policy

Implement:

- downstream key table migrations
- admin user, admin role, and admin audit table migrations
- upstream key-pool migration with secret storage metadata
- API key generation and hashing
- key verification extractor
- admin service functions for create, revoke, rotate, and inspect
- first admin surface
- database-backed admin role checks
- admin audit event writes
- emergency revoke flows
- key-policy cache
- per-key model restrictions
- Venice model fetch/cache for `/models?type=text`
- Venice extension allowlist
- request validation

Tests:

- missing auth
- bad auth
- revoked key
- newly issued key
- admin role required for key issuance
- admin role required for upstream key management
- admin action writes audit event
- emergency revoke takes effect without restart
- emergency revoke invalidates policy cache
- model allowed by default
- model denied by per-key restriction
- policy cache invalidation

## Milestone 3: Streaming

Implement:

- `VeniceClient::chat_completion_stream`
- SSE proxy body
- stream idle timeout
- disconnect propagation
- chunk-shape validation based on fixtures

Tests:

- fixture replay
- successful streaming proxy
- client disconnect
- upstream stream error before first chunk
- upstream stream error after partial chunks

## Milestone 4: Limits And Resilience

Implement:

- per-key request-per-minute limit
- global upstream concurrency limit
- per-key stream concurrency limit
- circuit breaker or adaptive concurrency for upstream Venice failures
- tracing-derived operational cache metrics
- usage event writes

Tests:

- rate limit exceeded
- stream concurrency exceeded
- global concurrency exceeded
- circuit breaker opens after repeated Venice failures
- circuit breaker recovers
- degraded Postgres during usage write does not leak prompt or panic request path
- degraded Postgres during required auth or policy lookup fails closed

## Milestone 5: Models API

Implement:

- `GET /v1/models`
- model catalog cache
- optional compatibility mapping support
- per-key filtering

Tests:

- all discovered text models visible by default
- per-key restricted model list
- Venice model discovery failure with stale cache

## Milestone 5.5: Optional Exact Response Cache

Defer until core gateway behavior is stable.

Implement only if explicitly requested:

- canonical request hashing
- per-key/account cache scope
- encrypted response body storage
- non-streaming cache hit/miss/bypass
- `x-gateway-cache` response header

Do not implement semantic caching.

## Milestone 6: Production Operations

Implement:

- OTLP trace/metric export
- optional `/metrics` if Prometheus scraping is required
- Dockerfile
- container health checks
- CI commands
- dependency audit
- deployment examples
- live smoke test opt-in
- database backup and restore documentation
- migration runbook and rollback notes
- retention policy commands or documented jobs

## First Concrete Tasks

1. Update `Cargo.toml` with the Milestone 0 dependency set.
2. Replace `src/main.rs` with `src/bin/gateway.rs` and a library entry point.
3. Add `Settings` with typed defaults and env parsing.
4. Add Axum router with `/healthz` and `/readyz`.
5. Add Postgres pool initialization.
6. Add first migration and Docker Compose.
7. Add tracing-first observability with OTEL-compatible field names.
8. Add smoke-level tests for settings and health routes.
9. Add admin/user role and upstream key-pool migrations before key issuance.
