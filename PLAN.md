# Production LLM Gateway Plan

## Goal

Build a production grade LLM gateway that exposes an OpenAI-compatible API to internal or external clients and uses Venice as the sole upstream provider.

The gateway should make Venice easy to consume safely at scale: a small pool of service-owned Venice credentials, gateway-issued downstream API keys for callers, predictable model policy, streaming support, observability, rate limits, request auditing, and operational controls.

Venice base URL:

```text
https://api.venice.ai/api/v1
```

Primary upstream endpoints:

- `POST /chat/completions`
- `GET /models`
- `GET /models/traits`
- `GET /models/compatibility_mapping`

## Initial Decisions

- Shared store: plan for Postgres from the start. Local development should use Docker Compose with Postgres rather than a separate SQLite path.
- Admin surface: unresolved. Decide between an internal admin HTTP API, a CLI, or both before implementing key issuance.
- Default model policy: allow all Venice text models discovered from `/models?type=text` by default, then constrain per downstream key/account as needed.
- Upstream Venice credentials: store them in a key-pool table from the start, with bootstrap insertion from a secret or admin workflow.
- Response caching: keep planned but do not implement in the initial milestones.
- Local deployment: Docker Compose.

## Current Starting Point

This repository is currently a minimal Rust binary crate:

- `Cargo.toml` defines the `llm-gateway-venice` package.
- `src/main.rs` only prints `Hello, world!`.

The first implementation should stay small: boot an HTTP service, proxy one non-streaming chat completion, and then expand toward production requirements.

## Product Requirements

- Provide an OpenAI-compatible API surface for common clients.
- Use Venice as the only inference provider. Do not add provider selection or fallback abstractions unless they simplify the Venice adapter itself.
- Support non-streaming and streaming chat completions.
- Support model discovery and model allowlisting.
- Cache low-risk operational data, such as model metadata and key policy lookups.
- Keep prompt/response caching disabled by default and make it explicitly opt-in per downstream key or account.
- Hide the Venice API key from callers.
- Authenticate callers with gateway-issued API keys.
- Issue, revoke, and rotate downstream gateway API keys so the gateway operator only needs to manage a few upstream Venice keys.
- Enforce per-key rate limits, request size limits, timeout budgets, and model permissions.
- Emit structured `tracing` spans/events and derived metrics without logging prompt or completion text by default.
- Return predictable OpenAI-style errors while preserving useful Venice error detail in safe fields.
- Be deployable as a container with health checks and graceful shutdown.

## Non-Goals

- Multi-provider routing.
- Automatic fallback to other LLM vendors.
- Prompt management, RAG, vector storage, or agent orchestration.
- Semantic caching or approximate prompt matching in the initial production slice.
- Tool/function calling for chat models in the initial production slice. Add it later only after validating Venice streaming tool-call chunks against OpenAI clients.
- Billing as a full product. The gateway should collect usage data, but invoicing can be added later.
- Persisting full prompt and response bodies by default.

## Proposed Rust Stack

- HTTP server: `axum`
- Async runtime: `tokio`
- HTTP client: `reqwest`
- Serialization: `serde`, `serde_json`
- Storage: Postgres from the start, with migrations and Docker Compose for local development
- Settings: in-app defaults plus typed environment variables for secrets and deployment-specific overrides
- Observability: `tracing`, `tracing-subscriber`, `tower-http`, and OpenTelemetry-compatible export
- Metrics: derived from `tracing` spans/events using OTEL semantic-convention-compatible field names where possible
- OpenAPI docs: `utoipa` or checked-in hand-authored API docs after the first API stabilizes
- Testing: unit tests, integration tests with a mock Venice server, and a small live smoke test gated behind `VENICE_API_KEYS`
- Rust version: edition 2024 with an explicit `rust-version` in `Cargo.toml`

## Architecture

```text
Client
  |
  | Authorization: Bearer <gateway_api_key>
  v
Gateway API replica(s)
  |                         \
  | auth, policy, limits,    \ upstream request
  | usage                     v
  v                      Venice Adapter
Gateway Store                |
  ^                          | Authorization: Bearer <selected Venice API key>
  |                          v
Admin API / CLI          Venice API
```

### Modules

- `main`: process entry point, settings loading, shutdown handling.
- `settings`: typed in-app defaults and deployment-specific environment overrides.
- `http`: route registration, request extractors, response helpers.
- `auth`: gateway API key issuance, verification, revocation, rotation, and caller identity.
- `policy`: model allowlists, feature permissions, request validation.
- `venice`: upstream client, request mapping, response mapping, retries, streaming.
- `limits`: rate limiting, concurrency limiting, request body limits.
- `cache`: model metadata cache, key-policy cache, and optional exact response cache.
- `observability`: tracing-first instrumentation, derived metrics, request IDs, health and readiness.
- `errors`: gateway error type and OpenAI-compatible error responses.
- `store`: Postgres-backed downstream key metadata, policy, quota, usage, and upstream Venice key pool records.
- `tests`: mock upstream fixtures and integration tests.

## Public API Surface

### Initial Endpoints

- `GET /healthz`: process is alive.
- `GET /readyz`: settings, secrets, gateway store, and upstream client are usable.
- `POST /v1/chat/completions`: OpenAI-compatible chat completions.

### Production API Endpoints

- `GET /v1/models`: OpenAI-compatible model list, filtered by gateway policy.
- Internal admin API or CLI: issue, revoke, rotate, and inspect downstream gateway keys. The exact admin surface is still a design decision, but authorization must be role-based and stored in Postgres.

### Later Endpoints

- `GET /v1/models/traits`: optional Venice trait passthrough, filtered by policy.
- `GET /v1/models/compatibility_mapping`: optional compatibility mapping passthrough.
- `GET /metrics`: optional Prometheus-compatible derived metrics endpoint, protected or bound to an internal port, only if the deployment needs scraping.

Browser access is not required for the initial server-to-server gateway. If browser clients become a requirement, add explicit CORS configuration and `OPTIONS` preflight handling for the affected routes.

## Request Handling Contract

For `POST /v1/chat/completions`:

1. Require `Authorization: Bearer <gateway_api_key>`.
2. Attach or generate an `x-request-id`.
3. Enforce request body size and JSON parse limits.
4. Validate required fields, especially `model` and `messages`.
5. Apply caller policy:
   - allowed models
   - max input size
   - max output tokens
   - streaming permission
   - Venice-specific feature permissions
6. Forward an OpenAI-compatible request to Venice at `/chat/completions`.
7. Forward safe Venice parameters only when explicitly allowed.
8. Normalize success and error responses.
9. Record structured span fields/events, derived metrics, and usage metadata.

The gateway should pass through standard OpenAI fields that Venice supports. Unknown fields should be rejected by default until there is a conscious compatibility decision.

## OpenAI Compatibility And Venice Extensions

Treat compatibility as an explicit contract, not a blanket JSON proxy.

- Maintain an allowlist of standard OpenAI request fields accepted by the gateway.
- Maintain an allowlist of Venice-specific extension fields accepted by the gateway.
- Strip or reject unsupported fields with a clear `invalid_request_error`.
- Preserve stable OpenAI response fields that clients expect.
- Strip Venice-only response metadata unless it is intentionally exposed.
- Synthesize only safe compatibility fields, such as `system_fingerprint`, when there is a documented client need.

Initial Venice extension policy:

- `venice_parameters`: supported only as a validated, policy-gated object.
- `enable_web_search`, `enable_web_scraping`, and related Venice tools: disabled by default per API key.
- `include_search_results_in_stream`: disabled until streaming wire behavior is validated.
- Venice native character or system prompt extensions: disabled for the first production slice.

Tool/function calling policy:

- Request fields such as `tools`, `tool_choice`, and streaming `tool_calls` chunks are out of scope for the initial production slice.
- If a caller needs tool use, add a dedicated compatibility spike and milestone because tool-call streaming has different validation and chunk assembly requirements than plain text.

Response normalization:

- Forward OpenAI-compatible top-level fields: `id`, `object`, `created`, `model`, `choices`, and `usage`.
- Forward OpenAI-compatible message fields: `role`, `content`, `refusal`, `tool_calls` only when tool use is explicitly in scope.
- Preserve `finish_reason` values known to OpenAI clients, including `stop`, `length`, `tool_calls`, and `content_filter` when Venice emits an equivalent condition.
- Convert unknown or malformed upstream response shapes into `502` rather than leaking raw upstream JSON.

## Streaming

Streaming is required for production readiness.

- Accept `stream: true` for chat completions.
- Proxy Venice server-sent events to the caller without buffering the full response, after the Venice wire format has been captured and documented.
- Propagate cancellation when the client disconnects.
- Apply an idle timeout so dead streams close.
- Confirm whether Venice honors `stream_options.include_usage`; capture usage when emitted and otherwise record best-effort request metadata.
- Validate `[DONE]` handling, chunk shapes, `finish_reason` values, and any Venice-specific fields before declaring OpenAI streaming compatibility.
- Use an explicit event/chunk allowlist for what is forwarded to clients.
- Avoid logging streamed token content.

## Venice Adapter

The Venice adapter owns all upstream behavior:

- Base URL defaults to `https://api.venice.ai/api/v1`.
- Upstream API keys come from a small operator-managed Venice key pool, loaded from secrets or a secure runtime store.
- Use a pooled `reqwest::Client` with connect, non-streaming, model-discovery, and streaming idle timeouts.
- Add `Authorization: Bearer <selected Venice API key>`.
- Set `Content-Type: application/json`.
- Forward `Accept-Encoding` only when response handling supports it.
- Forward `x-request-id` or a gateway request ID header to Venice for cross-system debugging when Venice accepts it.
- Convert upstream transport failures into gateway errors.
- Respect Venice rate limit and capacity errors.
- Track upstream health with a circuit breaker or adaptive concurrency limiter so Venice degradation does not exhaust all gateway worker capacity.

Retry policy:

- Retry idempotent model discovery requests on transient transport errors and `5xx`.
- Do not retry non-streaming chat completions by default unless the upstream request failed before bytes were sent and the behavior is proven safe.
- Never retry streaming completions after the stream has started.

## Model Policy

Model policy should be explicit.

- Fetch available Venice text models from `/models?type=text` when supported.
- Allow all discovered Venice text models by default.
- Store per-key model permissions as gateway-managed state.
- Optionally map friendly aliases to Venice model IDs.
- Reject unknown or disallowed models before contacting Venice.
- Cache model discovery briefly, with manual refresh on process restart.
- Validate stored per-key permissions against discovered Venice models during startup or readiness checks.
- Include model metadata in diagnostics without exposing sensitive settings.

Initial in-app defaults:

```rust
const DEFAULT_MODEL_POLICY: ModelPolicy = ModelPolicy::AllowAllDiscoveredTextModels;
```

## Authentication And Authorization

The gateway should issue its own downstream API keys. Callers never bring Venice credentials, and operators should not hand-edit downstream keys in a config file.

Each gateway-issued key should have:

- stable key ID
- secret hash, not plaintext
- display name
- owner or account ID
- enabled flag
- allowed models
- rate limit tier
- streaming permission
- creation, last-used, rotation, and revocation timestamps

Key lifecycle:

- create keys through an internal admin API or CLI, pending the admin-surface decision
- reveal the plaintext secret only once
- store only a hash of the secret
- revoke or rotate keys without restarting replicas
- support short-lived service tokens later if needed

Production replicas must verify keys against the shared Postgres gateway store. Local development should use Docker Compose with Postgres so schema, migrations, and query behavior match production.

## Admin Security And Emergency Revoke

Admin permissions should be database-backed, not encoded in config files or environment variables.

Admin identity and authorization:

- Store admin users, service accounts, or operator identities in Postgres.
- Store roles per user or account in Postgres.
- Require an admin role for key issuance, revocation, upstream key management, and policy changes.
- Keep the public OpenAI-compatible API separate from admin operations.
- Audit every admin action with actor ID, action, target, request ID, timestamp, and outcome.
- Use `ADMIN_BOOTSTRAP_TOKEN` only to create or recover the first admin identity; it must not be a permanent bypass around database-backed roles.

Suggested initial roles:

- `viewer`: inspect non-sensitive metadata and health.
- `key_admin`: issue, revoke, rotate, and inspect downstream gateway keys.
- `upstream_key_admin`: manage upstream Venice key-pool records.
- `policy_admin`: change model permissions, rate-limit tiers, and Venice extension permissions.
- `owner`: all admin permissions, including emergency revoke.

Emergency revoke must be first-class:

- Revoke a single downstream gateway key immediately.
- Revoke all downstream keys for an owner or account immediately.
- Disable a single upstream Venice key immediately.
- Disable the full upstream Venice key pool in an emergency.
- Invalidate key-policy caches when revoke state changes.
- Make revoked credentials fail without process restart.
- Emit high-severity audit events for emergency actions.

## Upstream Venice Key Pool

The gateway should manage a small pool of Venice API keys in Postgres from the start.

Each upstream key record should have:

- stable key ID
- encrypted secret or secret-manager reference
- display name
- enabled flag
- priority or weight
- health status
- last-used timestamp
- rate-limit or capacity metadata when known
- rotation and revocation timestamps

Encryption and secret handling:

- Prefer storing a secret-manager reference over raw encrypted key material when the deployment platform provides one.
- If storing encrypted key material in Postgres, use envelope encryption: a data-encryption key encrypts the Venice key, and a key-encryption key from KMS or another trusted secret manager wraps the data key.
- Store key version metadata so upstream keys can be re-encrypted during key rotation.
- Never log decrypted Venice keys, encrypted key blobs, or secret-manager references at high cardinality.
- Decrypt upstream keys only at the last responsible moment before sending a Venice request.
- Keep decrypted key material out of long-lived caches where practical.
- Local Docker Compose may use bootstrap plaintext only to seed the key-pool table, but runtime selection should still read from the key-pool path.
- Production launch requires either envelope encryption or secret-manager references; plaintext storage is not acceptable outside local development.

Selection policy:

- Start with simple round-robin or least-recently-used selection among enabled healthy keys.
- Mark keys unhealthy after repeated authentication, rate-limit, or capacity failures.
- Never expose upstream key IDs or secrets to downstream callers.
- Keep enough metadata to audit upstream usage without logging prompt or completion text.

## Rate Limits And Resource Controls

Apply limits before reaching Venice.

- Per-key requests per minute.
- Global concurrent upstream requests.
- Per-key concurrent streaming requests.
- Maximum request body bytes.
- Maximum messages per request.
- Maximum content bytes per message.
- Separate upstream timeout budgets for model discovery, non-streaming completions, and streaming idle detection.
- Circuit breaker or adaptive concurrency protection for Venice degradation.

Replicated deployments need shared rate-limit state or an explicitly accepted per-replica limit multiplier. Start with store-backed counters or Redis-compatible primitives once more than one replica is expected.

Token-per-minute limits should be deferred until usage data is reliable. First use request-per-minute, body size, and concurrency limits. If Venice streaming usage is unavailable, token estimation can begin with byte or character heuristics and later move to a tokenizer.

## Caching Strategy

Use caching to reduce latency and Venice load, but keep privacy and correctness ahead of hit rate.

### Operational Caches

These caches are safe and should be part of the core gateway:

- Model catalog cache for Venice `/models?type=text`, `/models/traits`, and `/models/compatibility_mapping`.
- Per-key policy cache for gateway-issued key metadata, model permissions, and rate-limit tier.
- Upstream health cache for circuit breaker state.

Operational cache requirements:

- Keep TTLs short and typed in code defaults.
- Invalidate key-policy cache entries immediately on key revocation, rotation, or permission changes.
- Treat cache misses as normal and fall back to the gateway store or Venice as appropriate.
- Never cache authentication failures longer than a very short negative-cache window, if at all.
- Expose cache hit, miss, stale, and invalidation metrics.

### Response Caching

Prompt/response caching is optional and disabled by default.

Enable it only for downstream keys or accounts that explicitly opt in because it may store sensitive prompt-derived data and can return stale or surprising results for nondeterministic model calls.

Response cache rules:

- Cache only exact request matches, never semantic or fuzzy matches.
- Scope cache entries by downstream account or key unless a caller explicitly allows shared cache use.
- Build cache keys from a canonical hash of safe request fields: model, messages, temperature, top_p, max tokens, Venice extension fields, and stream flag.
- Do not include plaintext prompts or completions in cache indexes.
- Store response bodies only if encrypted at rest or backed by a store with equivalent controls.
- Do not cache requests that include tools, files, images, audio, video, web search, web scraping, or other external side effects.
- Do not cache errors by default, except very short-lived upstream model metadata failures if needed.
- For streaming, populate the cache only after a stream completes successfully; never cache partial streams.
- Mark cached responses with internal metrics and optionally a response header such as `x-gateway-cache: hit`, but do not alter the OpenAI-compatible JSON body.

Response cache rollout:

1. Start with no response cache.
2. Add exact non-streaming response cache behind a per-key opt-in flag.
3. Add streaming cache replay only after the SSE wire format is stable and test covered.

## Error Model

Return OpenAI-style errors:

```json
{
  "error": {
    "message": "model is not allowed for this API key",
    "type": "invalid_request_error",
    "param": "model",
    "code": "model_not_allowed"
  }
}
```

Map core cases:

- `400`: invalid JSON, invalid request, unsupported parameter.
- `401`: missing or invalid gateway API key.
- `403`: valid key without permission for model or feature.
- `404`: unknown endpoint.
- `413`: request body too large.
- `429`: gateway rate limit exceeded or Venice rate limit surfaced safely.
- `499`: client cancelled, logged internally if the framework supports it.
- `502`: malformed or unexpected Venice response.
- `503`: Venice capacity or gateway overloaded.
- `504`: upstream timeout.

Moderation and safety responses:

- Preserve OpenAI-compatible `finish_reason: "content_filter"` when Venice emits an equivalent content-filtered completion.
- Map Venice safety or policy refusals to either a normal assistant refusal or a structured gateway error based on the upstream response shape.
- Do not invent moderation outcomes locally unless a gateway policy explicitly requires it.

## Observability

Use `tracing` as the canonical instrumentation API. Follow the `rig-core` approach: create GenAI spans with OpenTelemetry semantic-convention fields, predeclare fields that will be recorded later, and derive metrics from span fields/events rather than scattering ad hoc business counters.

Unlike some `rig-core` helper paths that can record serialized model inputs or outputs, this gateway must not record prompt or completion content by default. Add an explicit, narrowly scoped debug mode only for local development.

Span model:

- One root HTTP server span per inbound request.
- Child span for authentication.
- Child span for policy validation.
- Child span for rate limiting and concurrency admission.
- Child span for Postgres store calls when useful.
- Child span for Venice upstream HTTP calls.
- Child span or event lifecycle for streaming completions.

Use OTEL semantic-convention-compatible names where they exist for HTTP and database spans:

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
- `db.system.name`
- `db.collection.name`
- `error.type`

Use GenAI semantic convention fields for Venice inference spans, matching the `rig-core` style:

- span target: `llm_gateway_venice::completions`
- span names: `chat` and `chat_streaming`
- `gen_ai.operation.name = "chat"` or `"chat_streaming"`
- `gen_ai.provider.name = "venice"`
- `gen_ai.request.model`
- `gen_ai.response.id`
- `gen_ai.response.model`
- `gen_ai.response.finish_reasons`
- `gen_ai.usage.input_tokens`
- `gen_ai.usage.output_tokens`
- `gen_ai.usage.cache_read.input_tokens`
- `gen_ai.usage.cache_creation.input_tokens`
- `gen_ai.usage.reasoning_tokens`

Predeclare response and usage fields with `tracing::field::Empty` when creating spans, then record them after Venice returns response metadata or usage.

Gateway-specific fields should use a stable namespace for data not covered by HTTP, DB, or GenAI conventions:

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

Derived metrics should come from spans/events:

- request count by route, status, model, and downstream key tier
- request duration histogram
- upstream Venice request count and duration histogram
- rate-limit rejection count
- active stream gauge
- upstream error count
- token counters when usage data is available
- cache request, hit, bypass, stale, and invalidation counts

Export:

- Prefer OTLP export for traces and metrics.
- A Prometheus endpoint can be added later if the deployment requires scraping.
- Keep field names and cardinality bounded so exported metrics remain production-safe.

## Security

- Store upstream Venice API keys only in secrets management or a secure runtime store.
- Never return Venice API keys to clients.
- Hash gateway API keys at rest.
- Use constant-time comparison for key verification.
- Deny plaintext request logging.
- Set strict body size limits.
- Prefer TLS termination at a trusted ingress or load balancer.
- Configure CORS only for known browser clients, if browser access is required.
- Add dependency and container vulnerability scanning in CI.

## Application Defaults And Runtime State

Most service behavior should be set in code as typed defaults, not in a config file. The deployed service is one logical gateway that can run as multiple replicas.

Use environment variables or secret management only for values that genuinely vary by deployment:

```text
HOST=0.0.0.0
PORT=8080
RUST_LOG=info
VENICE_BASE_URL=https://api.venice.ai/api/v1
DATABASE_URL=...
ADMIN_BOOTSTRAP_TOKEN=...
```

`VENICE_API_KEYS` may exist only as a bootstrap convenience for local setup or first deployment. Runtime upstream key selection should use the Postgres key-pool table.

In-app defaults should cover:

- request body limits
- shutdown grace period
- Venice connect, model-discovery, non-streaming, and stream idle timeouts
- circuit breaker thresholds
- operational cache TTLs
- default model policy: allow all discovered Venice text models
- default per-key rate limit tier
- default streaming permission

Runtime state belongs in the gateway store:

- downstream gateway API key hashes and metadata
- per-key model permissions and tiers
- revocation and rotation state
- usage counters and audit metadata
- cache invalidation markers or version counters for key-policy data
- optional exact response cache entries when a downstream key or account opts in
- upstream Venice key pool records

## Testing Strategy

Unit tests:

- settings defaults and environment override parsing
- API key hashing and verification
- model policy
- upstream key-pool selection and health-state behavior
- operational cache TTL and invalidation behavior
- response cache key canonicalization
- request validation
- error mapping
- rate limiter behavior

Integration tests:

- Postgres migrations and repository behavior
- non-streaming chat completion through a mock Venice server
- streaming chat completion through a mock Venice server
- raw Venice streaming fixture replay, including `[DONE]`, usage chunks, and Venice-specific fields
- upstream timeout
- upstream `429`, `503`, and malformed JSON
- client cancellation during stream
- model list filtering
- key revocation invalidates cached policy data
- opt-in exact response cache hit, miss, and bypass cases

Live smoke test:

- gated behind `VENICE_API_KEYS`
- calls `/v1/models`
- optionally calls `/v1/chat/completions` with a tiny prompt and low token cap
- captures raw non-streaming and streaming response shapes for compatibility review
- never runs in default CI without explicit opt-in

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

## Deployment

Container requirements:

- non-root runtime user
- read-only filesystem where practical
- health check against `/healthz`
- readiness check against `/readyz`
- graceful shutdown on `SIGTERM`
- configurable port

Local development:

- provide `docker-compose.yml` with Postgres and the gateway service
- run migrations automatically or through a documented command
- support seeding an initial admin token and upstream Venice key pool entry

Runtime platform:

- run one logical stateless gateway service, replicated horizontally behind a load balancer
- keep downstream key metadata, policy, quota, and usage state in the shared gateway store
- keep upstream Venice key pool records in the shared gateway store, with encrypted secrets or secret-manager references
- use shared rate-limit state when more than one replica is active

## Database Operations

Postgres is a production dependency and needs operational rules from the start.

- Use checked-in migrations for every schema change.
- Run migrations explicitly during deploy or through a documented release command, not as an uncontrolled side effect of serving traffic.
- Make backwards-compatible migrations the default: expand, deploy, backfill, contract.
- Document rollback strategy for each non-trivial migration.
- Configure connection pool size, acquire timeout, idle timeout, and query timeout through typed defaults with deployment overrides.
- Readiness should fail when Postgres is unreachable or required migrations are missing.
- Liveness should not fail solely because Postgres is temporarily unavailable.
- Add backup and restore expectations for production Postgres before launch.
- Add retention policies for usage events, admin audit events, model catalog snapshots, compatibility fixtures, traces, and logs.
- Avoid storing prompt or completion text in database rows by default.
- Test degraded database behavior: startup without Postgres, lost connection, slow queries, and migration mismatch.

## Milestones

### Milestone 0: Project Foundation

- Replace `Hello, world!` with an `axum` server.
- Add typed app settings with in-app defaults and environment overrides for secrets/deployment values.
- Add Docker Compose with Postgres for local development.
- Add migration tooling and initial database connection health checks.
- Add database readiness checks for connectivity and migration state.
- Add structured logging.
- Add `/healthz` and `/readyz`.
- Add graceful shutdown.
- Add basic CI commands to documentation.

Acceptance criteria:

- `cargo run` starts the service.
- `docker compose up` starts Postgres and the gateway locally.
- `GET /healthz` returns `200`.
- `GET /readyz` reports unhealthy when Postgres is unreachable or migrations are missing.
- Missing required secrets or invalid environment overrides fail fast with a useful error.

### Milestone 0.5: Venice Wire Compatibility Spike

- Make live, opt-in calls to Venice with `VENICE_API_KEYS`.
- Capture raw non-streaming chat completion responses.
- Capture raw streaming chat completion responses.
- Confirm `[DONE]` behavior, chunk shape, `finish_reason` values, and Venice-specific fields.
- Confirm whether `stream_options.include_usage` is honored.
- Confirm which Venice-specific request fields should be allowed, stripped, or rejected.
- Document response normalization rules before implementing the production proxy.

Acceptance criteria:

- The repo contains fixtures or notes describing Venice non-streaming and streaming wire behavior.
- The implementation scope for `venice_parameters`, usage reporting, and SSE forwarding is explicit.

### Milestone 1: Thin Venice Chat Proxy

- Add `POST /v1/chat/completions`.
- Accept OpenAI-compatible JSON.
- Forward to Venice `/chat/completions`.
- Use the Postgres-backed Venice key pool.
- Normalize Venice success responses according to the compatibility rules from Milestone 0.5.
- Add mock-upstream integration tests.

Acceptance criteria:

- A caller can get a non-streaming chat completion through the gateway.
- Venice credentials are never accepted from or returned to callers.

### Milestone 2: Gateway Auth And Policy

- Add gateway API key authentication.
- Add gateway-issued downstream key creation, hashing, verification, revocation, and rotation.
- Add Postgres-backed gateway store repositories.
- Decide and implement the first admin surface for key issuance: CLI, internal HTTP API, or both.
- Add database-backed admin users and roles.
- Add admin audit events for key and policy changes.
- Add emergency revoke flows for downstream keys, accounts, and upstream Venice keys.
- Add short-lived key-policy cache with revocation and permission-change invalidation.
- Add per-key model restrictions with default access to all discovered Venice text models.
- Add Venice model fetch/cache for `/models?type=text`.
- Validate stored per-key permissions against discovered Venice models.
- Add explicit Venice extension allowlist and policy checks.
- Add request body and field validation.
- Add OpenAI-compatible error responses.

Acceptance criteria:

- Missing, invalid, and unauthorized keys return correct errors.
- Newly issued downstream keys can call the gateway without exposing Venice credentials.
- Revoked keys stop working without restarting the service.
- Revoked or modified keys invalidate cached policy data promptly.
- Emergency revoke takes effect without process restart.
- Admin actions require a database-backed role and emit audit events.
- Disallowed models are rejected before contacting Venice.
- Retired or misspelled per-key model restrictions fail readiness or are clearly rejected.

### Milestone 3: Streaming

- Support `stream: true`.
- Proxy server-sent events using the allowlisted chunk shapes from the compatibility spike.
- Propagate disconnect cancellation.
- Add stream idle timeout.
- Include usage data only when Venice reliably provides it.
- Add streaming integration tests.

Acceptance criteria:

- OpenAI-compatible streaming clients can consume gateway responses.
- Cancelled clients close upstream work promptly.

### Milestone 4: Limits And Resilience

- Add per-key rate limits.
- Add global and per-key concurrency limits.
- Add shared rate-limit state for replicated deployments.
- Add separate non-streaming, model-discovery, and streaming idle timeout budgets.
- Add retry policy for model discovery.
- Add Venice circuit breaker or adaptive concurrency limiting.
- Add tracing-derived operational cache metrics for model metadata, key policy, and circuit breaker state.
- Add safe handling for Venice `429`, `503`, and `504`.
- Defer token-per-minute limiting unless usage reporting is confirmed reliable.
- Add degraded Postgres behavior tests for rate limits and usage writes.

Acceptance criteria:

- Load tests show predictable rejection instead of unbounded queueing.
- Transient model discovery errors do not take down the service.
- Sustained Venice `5xx` responses trip protective behavior instead of exhausting all gateway concurrency.

### Milestone 5: Model Discovery

- Add `GET /v1/models`.
- Filter models by gateway policy.
- Add optional compatibility mapping support.

Acceptance criteria:

- Clients can discover only models they are allowed to use.
- Public model listing uses the fetch/cache layer introduced in Milestone 2.

### Milestone 5.5: Optional Exact Response Cache

- Add opt-in exact response caching for non-streaming chat completions.
- Scope cache entries by downstream account or key.
- Use canonical request hashing without plaintext prompt indexes.
- Bypass cache for requests with external side effects or unsupported multimodal fields.
- Add tracing-derived cache hit, miss, bypass, and invalidation metrics.

Acceptance criteria:

- Response caching is disabled unless explicitly enabled for a downstream key or account.
- Cached responses are returned only for exact matching requests in the same cache scope.
- Streaming responses are not cached until a later milestone.

### Milestone 6: Production Operations

- Add OTLP tracing/metrics export.
- Add a Prometheus metrics endpoint only if the deployment needs scraping.
- Add database backup, restore, migration, and retention documentation.
- Add container image.
- Add deployment examples.
- Add dependency audit and container scanning.
- Add live smoke test opt-in.

Acceptance criteria:

- Operators can deploy, monitor, and roll back the gateway.
- CI blocks formatting, lint, test, and known vulnerable dependency failures.

## Open Questions

- Should the first admin surface be CLI-only, internal HTTP API, or both?
- Should usage records be stored durably from day one?
- Will browser clients call the gateway directly, requiring CORS?
- What latency and throughput targets should drive rate limits and deployment sizing?

## Definition Of Production Ready

The gateway is production ready when:

- It supports non-streaming and streaming chat completions.
- It authenticates every caller.
- It enforces model policy and resource limits before contacting Venice.
- It has structured tracing-first observability, derived metrics, and health checks.
- It handles upstream failures with predictable errors.
- It has integration tests for core success and failure paths.
- It ships as a hardened container.
- It can move across local, staging, and production using environment overrides, secrets, and gateway-managed runtime state rather than hand-edited config files.
