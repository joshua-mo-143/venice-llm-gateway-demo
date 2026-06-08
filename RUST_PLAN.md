# Rust Implementation Plan

## Purpose

Translate `PLAN.md` into a concrete Rust implementation plan for `llm-gateway-venice`.

The target system is an OpenAI-compatible LLM gateway implemented in Rust. It uses Venice as the only upstream provider, stores gateway runtime state in Postgres, manages a small upstream Venice API key pool, and issues its own downstream API keys to callers.

## Current Repo State

The repository is a minimal Rust binary crate:

```text
Cargo.toml
src/main.rs
```

`Cargo.toml` currently has no dependencies. The implementation should grow the crate deliberately, starting with an HTTP server, settings, Postgres connectivity, and health checks before adding inference behavior.

## Rust Stack

Use these crates unless implementation evidence suggests a better local choice:

- Web framework: `axum`
- Async runtime: `tokio`
- Middleware stack: `tower`, `tower-http`
- HTTP client: `reqwest`
- Serialization: `serde`, `serde_json`
- Postgres: `sqlx` with `runtime-tokio-rustls`, `postgres`, `uuid`, `chrono`, and `json` features
- Migrations: `sqlx::migrate!` or `sqlx-cli` managed migrations
- Errors: `thiserror` for internal errors, `anyhow` only at process boundaries
- Observability: `tracing`, `tracing-subscriber`, `tower-http::trace`, `tracing-opentelemetry`
- OpenTelemetry export: `opentelemetry`, `opentelemetry_sdk`, `opentelemetry-otlp`
- Metrics: derive from `tracing` spans/events in an OTEL semantic-convention-compatible style; add Prometheus export later only if needed
- IDs: `uuid`
- Time: `chrono` for `sqlx` compatibility with Postgres `timestamptz`
- Secrets and hashing: `argon2`, `rand`, `subtle`, `secrecy`
- CLI: `clap`
- Test helpers: `wiremock` or `httpmock`, `testcontainers` if needed for Postgres integration tests

Pin `rust-version` in `Cargo.toml` once the first dependency set is chosen.

## Binary Layout

Start as one crate with one public library plus binaries:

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

`src/bin/gateway.rs` should start the HTTP service. `src/bin/gateway-admin.rs` should provide local/admin operations until the admin HTTP surface is decided.

## Settings

Keep service behavior in typed code defaults. Use environment variables only for deployment-specific values and secrets.

Initial settings:

```rust
pub struct Settings {
    pub server: ServerSettings,
    pub database: DatabaseSettings,
    pub venice: VeniceSettings,
    pub auth: AuthSettings,
    pub secrets: SecretSettings,
    pub limits: LimitSettings,
    pub cache: CacheSettings,
}
```

Required environment variables:

- `DATABASE_URL`
- `ADMIN_BOOTSTRAP_TOKEN` for initial admin operations

Optional environment variables:

- `HOST`, default `0.0.0.0`
- `PORT`, default `8080`
- `RUST_LOG`, default `info`
- `VENICE_BASE_URL`, default `https://api.venice.ai/api/v1`
- `VENICE_API_KEYS`, bootstrap-only convenience for local setup or first deployment
- `KEY_ENCRYPTION_KEY_REF`, production reference for envelope encryption or secret-manager-backed upstream keys

Do not introduce a general config file unless a later deployment need is clear.

## App State

Use an explicit shared state object:

```rust
#[derive(Clone)]
pub struct AppState {
    pub settings: Arc<Settings>,
    pub db: PgPool,
    pub venice: VeniceClient,
    pub key_policy_cache: KeyPolicyCache,
    pub model_catalog_cache: ModelCatalogCache,
    pub rate_limiter: RateLimiter,
}
```

Route handlers should depend on `State<AppState>` and narrow service structs rather than global statics.

## Database Schema

Use Postgres from the start. Migrations should create the following initial tables.

### `gateway_api_keys`

Stores downstream caller keys.

Columns:

- `id uuid primary key`
- `key_prefix text not null unique`
- `secret_hash text not null`
- `display_name text not null`
- `owner_id text`
- `enabled boolean not null default true`
- `allowed_models text[]`
- `rate_limit_tier text not null`
- `allow_streaming boolean not null default true`
- `allow_venice_extensions boolean not null default false`
- `allow_response_cache boolean not null default false`
- `created_at timestamptz not null`
- `last_used_at timestamptz`
- `rotated_at timestamptz`
- `revoked_at timestamptz`
- `emergency_revoked_at timestamptz`
- `policy_version bigint not null default 1`

`allowed_models = NULL` means all discovered Venice text models are allowed. An empty array means no model access.

### `admin_users`

Stores database-backed admin identities.

Columns:

- `id uuid primary key`
- `external_subject text unique`
- `display_name text not null`
- `enabled boolean not null default true`
- `created_at timestamptz not null`
- `last_seen_at timestamptz`
- `revoked_at timestamptz`

`external_subject` can point at an identity-provider subject later. Local development can use a bootstrap-created admin user.

### `admin_roles`

Stores roles assigned per admin user.

Columns:

- `admin_user_id uuid not null references admin_users(id)`
- `role text not null`
- `created_at timestamptz not null`
- `created_by uuid references admin_users(id)`
- primary key `(admin_user_id, role)`

Initial roles:

- `viewer`
- `key_admin`
- `upstream_key_admin`
- `policy_admin`
- `owner`

### `admin_audit_events`

Stores audit records for admin actions.

Columns:

- `id uuid primary key`
- `actor_admin_user_id uuid references admin_users(id)`
- `request_id text`
- `action text not null`
- `target_type text not null`
- `target_id text`
- `outcome text not null`
- `reason text`
- `metadata jsonb not null default '{}'`
- `created_at timestamptz not null`

### `venice_api_keys`

Stores upstream Venice key-pool entries.

Columns:

- `id uuid primary key`
- `key_name text not null`
- `secret_ciphertext bytea` or `secret_ref text`
- `secret_nonce bytea`
- `secret_key_version text`
- `secret_storage_mode text not null`
- `enabled boolean not null default true`
- `priority integer not null default 100`
- `weight integer not null default 1`
- `health_status text not null default 'healthy'`
- `last_used_at timestamptz`
- `last_error_code text`
- `last_error_at timestamptz`
- `consecutive_failures integer not null default 0`
- `created_at timestamptz not null`
- `rotated_at timestamptz`
- `revoked_at timestamptz`
- `emergency_disabled_at timestamptz`

`secret_storage_mode` should distinguish `secret_ref`, `envelope_encrypted`, and `local_bootstrap`. Production must use `secret_ref` or `envelope_encrypted`.

For the first local implementation, plaintext may appear only as bootstrap input that seeds the key-pool table. Runtime code should still access upstream keys through the same secret-resolution interface used in production.

### `usage_events`

Stores request metadata without prompt or completion text.

Columns:

- `id uuid primary key`
- `request_id text not null`
- `gateway_key_id uuid`
- `venice_key_id uuid`
- `route text not null`
- `model text`
- `stream boolean not null`
- `status_code integer not null`
- `error_code text`
- `input_tokens integer`
- `output_tokens integer`
- `estimated_input_bytes integer`
- `estimated_output_bytes integer`
- `gateway_latency_ms integer`
- `upstream_latency_ms integer`
- `created_at timestamptz not null`

### `model_catalog_cache`

Optional persistent snapshot of Venice model metadata.

Columns:

- `model_id text primary key`
- `model_type text not null`
- `raw_json jsonb not null`
- `fetched_at timestamptz not null`
- `expires_at timestamptz not null`

### `response_cache_entries`

Planned for Milestone 5.5, not initial implementation.

Columns:

- `id uuid primary key`
- `scope_type text not null`
- `scope_id text not null`
- `request_hash text not null`
- `response_ciphertext bytea not null`
- `model text not null`
- `created_at timestamptz not null`
- `expires_at timestamptz not null`

Add a unique index on `(scope_type, scope_id, request_hash)`.

## OpenAI Types

Implement only the OpenAI-compatible surface required by the milestones.

Initial request type:

```rust
pub struct ChatCompletionRequest {
    pub model: String,
    pub messages: Vec<ChatMessage>,
    pub stream: Option<bool>,
    pub temperature: Option<f32>,
    pub top_p: Option<f32>,
    pub max_tokens: Option<u32>,
    pub stream_options: Option<StreamOptions>,
    pub venice_parameters: Option<serde_json::Value>,
}
```

Use `#[serde(deny_unknown_fields)]` only after the accepted field list is complete enough. During the wire-compatibility spike, parse unknown fields into a map and reject them through policy so errors are controlled.

Out of scope initially:

- `tools`
- `tool_choice`
- multimodal message parts
- files
- images
- audio
- video

## Error Model

Create a single gateway error type:

```rust
pub enum GatewayError {
    Unauthorized,
    Forbidden { code: &'static str, message: String },
    InvalidRequest { code: &'static str, param: Option<String>, message: String },
    RateLimited,
    UpstreamTimeout,
    UpstreamUnavailable,
    BadUpstreamResponse,
    Internal(anyhow::Error),
}
```

Implement `IntoResponse` to return OpenAI-style JSON:

```json
{
  "error": {
    "message": "...",
    "type": "invalid_request_error",
    "param": "model",
    "code": "model_not_allowed"
  }
}
```

Do not leak raw Venice error bodies unless they are explicitly sanitized.

## Request Flow

`POST /v1/chat/completions` should follow this order:

1. Extract or create `x-request-id`.
2. Enforce body size via `DefaultBodyLimit` or `RequestBodyLimitLayer`.
3. Parse JSON into accepted OpenAI-compatible request type.
4. Authenticate downstream gateway API key.
5. Load key policy from `KeyPolicyCache`, falling back to Postgres.
6. Validate request fields, model permission, streaming permission, and Venice extension policy.
7. Acquire per-key and global concurrency/rate-limit permits.
8. Select an enabled healthy Venice key from the Postgres-backed key pool.
9. Send request through `VeniceClient`.
10. Normalize response into OpenAI-compatible JSON or SSE.
11. Record structured span fields/events and usage metadata.
12. Update key last-used and upstream key health metadata asynchronously when safe.

## Venice Client

`VeniceClient` should wrap a `reqwest::Client`.

Responsibilities:

- Build upstream URLs relative to `VENICE_BASE_URL`.
- Attach selected upstream key as `Authorization: Bearer ...`.
- Set request IDs where useful.
- Apply separate timeouts:
  - connect timeout
  - model discovery timeout
  - non-streaming completion timeout
  - streaming idle timeout
- Map upstream status codes to `GatewayError`.
- Keep retry logic narrow:
  - retry model discovery on transient transport errors and `5xx`
  - do not retry chat completions unless proven safe before bytes are sent
  - never retry a stream after bytes have been emitted

## Streaming

Implement streaming after the Venice wire-compatibility spike.

Use `reqwest::Response::bytes_stream()` and convert upstream bytes into an Axum streaming body or SSE-compatible response.

Requirements:

- Preserve OpenAI-compatible SSE framing.
- Validate allowed chunk shapes from the captured fixtures.
- Propagate client disconnect cancellation.
- Enforce stream idle timeout.
- Do not buffer the full response.
- Do not log streamed content.
- Do not cache partial streams.

Test streaming with fixture replay before relying on live Venice behavior.

## Auth And Key Issuance

Downstream API keys should be gateway-issued.

Key format:

```text
lgv_<key_id_prefix>_<secret>
```

Implementation:

- Generate at least 256 bits of random secret material.
- Store only an Argon2 hash.
- Store a short non-secret `key_prefix` for lookup.
- Use constant-time comparison for verification.
- Reveal plaintext only once.

Admin surface is unresolved in `PLAN.md`. For implementation, keep key-management operations behind service functions that can be called from either:

- `gateway-admin` CLI
- internal admin HTTP routes

This prevents the admin-surface decision from infecting core auth logic.

Admin operations must authorize against database-backed roles. `ADMIN_BOOTSTRAP_TOKEN` can create or recover the first `owner`, but it must not bypass role checks for normal operation.

Admin service functions should:

- load the admin identity
- verify required role
- execute the requested change in a transaction
- increment affected policy versions
- write an `admin_audit_events` row
- trigger cache invalidation through version changes or explicit invalidation markers

Emergency revoke service functions should support:

- revoke one downstream gateway key
- revoke all downstream keys for an owner/account
- disable one upstream Venice key
- disable all upstream Venice keys

Emergency revoke should set dedicated emergency timestamp columns and emit high-severity audit events.

## Upstream Key Pool

Implement a repository and selector:

```rust
pub trait VeniceKeyRepository {
    async fn list_enabled(&self) -> Result<Vec<VeniceKeyRecord>, StoreError>;
    async fn mark_used(&self, id: Uuid) -> Result<(), StoreError>;
    async fn record_failure(&self, id: Uuid, code: &str) -> Result<(), StoreError>;
    async fn emergency_disable(&self, id: Uuid, actor: AdminActor) -> Result<(), StoreError>;
}

pub trait VeniceKeySelector {
    fn select(&self, keys: &[VeniceKeyRecord]) -> Option<VeniceKeyRecord>;
}
```

Start with least-recently-used among enabled healthy keys. Add priority/weight once multiple keys exist.

Resolve upstream secrets through a small abstraction:

```rust
pub trait UpstreamSecretResolver {
    async fn resolve(&self, record: &VeniceKeyRecord) -> Result<SecretString, SecretError>;
}
```

Implementations:

- `SecretRefResolver` for production secret-manager references.
- `EnvelopeEncryptionResolver` for encrypted key material stored in Postgres.
- `LocalBootstrapResolver` only for local development seeding.

Envelope encryption requirements:

- decrypt only immediately before an upstream Venice request
- keep decrypted values in `SecretString`
- avoid logging secret refs, ciphertext, nonces, or decrypted values
- store key-version metadata so ciphertext can be re-encrypted during rotation
- make production startup fail if upstream keys use local bootstrap plaintext storage

## Database Operations

Database behavior should be implemented deliberately, not left to defaults.

`DatabaseSettings` should include:

- `max_connections`
- `min_connections`
- `acquire_timeout_ms`
- `idle_timeout_ms`
- `max_lifetime_ms`
- `query_timeout_ms`
- `require_migrations_current`

Readiness should verify:

- Postgres connectivity
- pool acquisition within timeout
- required migrations are applied
- at least one enabled upstream key exists unless the service is intentionally booted in setup mode

Liveness should verify only that the process event loop is alive.

Migration policy:

- keep migrations in `migrations/`
- prefer backwards-compatible expand/deploy/backfill/contract changes
- document rollback for non-trivial migrations
- test migration application against Docker Compose Postgres

Retention policy should be implemented as scheduled jobs or admin commands later:

- prune usage events by age
- prune admin audit events only according to compliance needs
- expire model catalog snapshots
- remove response cache entries after TTL

## Model Discovery

Implement `GET /models?type=text` fetch in `VeniceClient`.

Runtime behavior:

- On readiness, verify Venice is reachable if at least one upstream key is configured.
- Cache model catalog in memory with a short TTL.
- Persist the latest model snapshot in Postgres if useful for readiness diagnostics.
- Default policy allows all discovered text models.
- Per-key restrictions are checked against discovered model IDs.

Public `GET /v1/models` can come later, but the model discovery client and cache are needed earlier for policy.

## Caching

Implement operational caches early:

- `ModelCatalogCache`
- `KeyPolicyCache`
- upstream health/circuit-breaker state

Do not implement response caching until Milestone 5.5.

Cache invalidation:

- Include `policy_version` on downstream key records.
- Cache key-policy entries by key ID and policy version.
- Increment `policy_version` on revocation, rotation, model permission changes, tier changes, and streaming permission changes.
- Keep TTLs short so missed invalidation does not persist long.

## Rate Limits

Start simple:

- per-key requests per minute
- per-key concurrent streams
- global concurrent upstream requests
- request body size

For a replicated deployment, prefer Postgres-backed counters only if traffic is low. If higher throughput is expected, add Redis-compatible primitives later. Until then, document whether limits are global or per replica.

Token-per-minute limits are deferred until Venice usage data is reliable.

## Observability

Set up tracing in Milestone 0. Follow the concrete `rig-core` style: provider calls run inside named `tracing` spans, GenAI semantic convention fields are attached directly to those spans, response and usage fields are predeclared as `tracing::field::Empty`, and later provider response data records into the active span.

Do not scatter direct metric increments through handlers and services unless there is no reasonable span/event representation. Spans are the primary observability contract.

### Crate Structure

`observability::tracing` should:

- initialize `tracing_subscriber`
- configure fmt output for local development
- install an OpenTelemetry layer when OTLP export is configured
- apply `EnvFilter`

`observability::otel` should:

- configure OTLP exporters
- set service resource attributes such as `service.name`, `service.version`, and `deployment.environment`
- own shutdown/flushing behavior

`observability::fields` should centralize field names so handlers do not invent new labels.

Use the same subscriber shape as the rig examples:

```rust
let exporter = opentelemetry_otlp::SpanExporter::builder()
    .with_http()
    .with_protocol(opentelemetry_otlp::Protocol::HttpBinary)
    .build()?;

let provider = opentelemetry_sdk::trace::SdkTracerProvider::builder()
    .with_batch_exporter(exporter)
    .with_resource(resource)
    .build();

let otel_layer = tracing_opentelemetry::layer().with_tracer(tracer);
tracing_subscriber::registry()
    .with(filter_layer)
    .with(fmt_layer)
    .with(otel_layer)
    .init();
```

### Span Model

Create a root request span from `tower_http::trace::TraceLayer` or an equivalent custom layer.

Root HTTP span fields should use OTEL semantic conventions where possible:

- `http.request.method`
- `url.path`
- `url.query`
- `http.response.status_code`
- `network.protocol.name`
- `network.protocol.version`
- `server.address`
- `server.port`
- `user_agent.original`
- `client.address`
- `error.type`

Gateway-specific fields should use stable names:

- `llm.gateway.request_id`
- `llm.gateway.key_id`
- `llm.gateway.route`
- `llm.request.stream`
- `llm.request.max_tokens`
- `llm.upstream.key_id`
- `llm.upstream.status_code`
- `llm.upstream.retry_count`
- `llm.cache.kind`
- `llm.cache.hit`
- `llm.error.code`

Child spans:

- `gateway.auth`
- `gateway.policy`
- `gateway.rate_limit`
- `gateway.store`
- `gateway.cache`
- `venice.http`
- `venice.stream`

### GenAI Span Fields

For Venice chat completions, create spans like `rig-core` provider implementations:

```rust
let span = tracing::info_span!(
    target: "llm_gateway_venice::completions",
    "chat",
    gen_ai.operation.name = "chat",
    gen_ai.provider.name = "venice",
    gen_ai.request.model = %request.model,
    gen_ai.response.id = tracing::field::Empty,
    gen_ai.response.model = tracing::field::Empty,
    gen_ai.response.finish_reasons = tracing::field::Empty,
    gen_ai.usage.input_tokens = tracing::field::Empty,
    gen_ai.usage.output_tokens = tracing::field::Empty,
    gen_ai.usage.cache_read.input_tokens = tracing::field::Empty,
    gen_ai.usage.cache_creation.input_tokens = tracing::field::Empty,
    gen_ai.usage.reasoning_tokens = tracing::field::Empty,
    llm.gateway.request_id = %request_id,
    llm.gateway.key_id = %gateway_key_id,
    llm.upstream.key_id = tracing::field::Empty,
);
```

For streaming, use span name `chat_streaming` and `gen_ai.operation.name = "chat_streaming"`.

Add a local helper trait similar to `rig_core::telemetry::SpanCombinator`:

```rust
pub trait GenAiSpanExt {
    fn record_token_usage(&self, usage: &Usage);
    fn record_response_metadata(&self, response: &ChatCompletionResponse);
    fn record_finish_reasons(&self, reasons: &[String]);
}
```

Use `tracing::Span::current().record(...)` to fill response metadata and usage after Venice responds.

Never include prompt or completion text in span fields, events, logs, or metrics.

Do not record `gen_ai.input.messages`, `gen_ai.output.messages`, or `gen_ai.system_instructions` in production. They are available in `rig-core`, but this gateway has a stricter privacy posture.

### Derived Metrics

Derive metrics from spans/events for:

- request count and duration by route, status, model, and downstream key tier
- upstream Venice request count and duration
- rate-limit rejections
- active streams
- upstream errors
- token counts when Venice returns usage
- cache hits, misses, bypasses, stale entries, and invalidations

Prefer OTLP metric export. Add a Prometheus `/metrics` endpoint later only if the deployment needs scrape compatibility.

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

## Milestone Execution Plan

### Milestone 0: Foundation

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

Acceptance tests:

- service boots
- health returns `200`
- readiness fails without database
- Docker Compose starts Postgres and gateway

### Milestone 0.5: Venice Wire Compatibility Spike

Implement a temporary or gated command:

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

### Milestone 1: Thin Chat Proxy

Implement:

- OpenAI chat request/response structs
- `VeniceClient::chat_completion`
- upstream key-pool repository
- simple upstream key selector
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

### Milestone 2: Downstream Auth And Policy

Implement:

- downstream key table migrations
- admin user, admin role, and admin audit table migrations
- API key generation and hashing
- key verification extractor
- admin service functions for create/revoke/rotate
- first admin surface, still to be decided
- database-backed admin role checks
- admin audit event writes
- emergency revoke for downstream keys, accounts, individual upstream keys, and the full upstream key pool
- upstream key-pool secret resolver with production-safe storage modes
- key-policy cache
- per-key model restrictions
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

### Milestone 3: Streaming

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

### Milestone 4: Limits And Resilience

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
- degraded Postgres during usage write does not leak prompt or panic the request path
- degraded Postgres during required auth or policy lookup fails closed

### Milestone 5: Models API

Implement:

- `GET /v1/models`
- model catalog cache
- optional compatibility mapping support
- per-key filtering

Tests:

- all discovered text models visible by default
- per-key restricted model list
- Venice model discovery failure with stale cache

### Milestone 5.5: Optional Exact Response Cache

Defer until core gateway behavior is stable.

Implement only if explicitly requested:

- canonical request hashing
- per-key/account cache scope
- encrypted response body storage
- non-streaming cache hit/miss/bypass
- `x-gateway-cache` response header

Do not implement semantic caching.

### Milestone 6: Production Operations

Implement:

- OTLP trace/metric export
- optional `/metrics` if Prometheus scraping is required
- database backup and restore documentation
- migration runbook and rollback notes
- retention policy commands or documented jobs
- Dockerfile
- container health checks
- CI commands
- dependency audit
- deployment examples
- live smoke test opt-in

## First Concrete Tasks

1. Update `Cargo.toml` with the Milestone 0 dependency set.
2. Replace `src/main.rs` with `src/bin/gateway.rs` and a library entry point.
3. Add `Settings` with typed defaults and env parsing.
4. Add Axum router with `/healthz` and `/readyz`.
5. Add Postgres pool initialization.
6. Add first migration and Docker Compose.
7. Add tracing-first observability with OTEL-compatible field names.
8. Add smoke-level tests for settings and health routes.
9. Add admin/user role and upstream key-pool migrations before building key issuance.

## Guardrails

- Do not log prompt or completion text.
- Do not accept caller-provided Venice credentials.
- Do not add other upstream providers.
- Do not implement response caching until the opt-in milestone.
- Keep Venice-specific extensions policy-gated.
- Keep admin operations separate from public OpenAI-compatible routes.
- Require database-backed admin roles for admin operations.
- Treat emergency revoke as a production-critical path.
- Use production-safe upstream key secret resolution; plaintext is local-bootstrap only.
- Add database migration and readiness behavior with every schema-affecting change.
- Keep handlers thin; put behavior in services and repositories.
