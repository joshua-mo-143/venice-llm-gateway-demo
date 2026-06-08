# Rust Implementation Todos

Use this checklist to build the gateway incrementally without loading the full plan at once.

## Milestone 0: Foundation

- [ ] Add the Milestone 0 dependency set to `Cargo.toml`.
- [ ] Pin `rust-version` in `Cargo.toml`.
- [ ] Replace `src/main.rs` with `src/bin/gateway.rs` and `src/lib.rs`.
- [ ] Add `settings` with typed in-app defaults and environment overrides.
- [ ] Add `app` and `state` modules with `AppState`.
- [ ] Add `observability` scaffolding using `tracing`, `tracing-subscriber`, and optional OTLP.
- [ ] Add an Axum router with `GET /healthz`.
- [ ] Add `GET /readyz` with Postgres connectivity and migration-state checks.
- [ ] Add Postgres pool initialization through `sqlx`.
- [ ] Add initial migration tooling.
- [ ] Add Docker Compose with `gateway` and `postgres`.
- [ ] Add smoke tests for settings and health/readiness routes.

## Milestone 0.5: Venice Wire Compatibility Spike

- [ ] Add a gated `gateway-admin venice-spike` command.
- [ ] Load upstream Venice keys from `VENICE_API_KEYS` or the key-pool table.
- [ ] Call Venice `/models?type=text`.
- [ ] Capture sanitized non-streaming `/chat/completions` fixtures.
- [ ] Capture sanitized streaming `/chat/completions` fixtures.
- [ ] Verify `[DONE]`, chunk shape, `finish_reason`, usage fields, and Venice-specific fields.
- [ ] Confirm whether `stream_options.include_usage` is honored.
- [ ] Document the accepted request/response normalization rules.

## Milestone 1: Thin Chat Proxy

- [ ] Add OpenAI-compatible chat request/response structs.
- [ ] Add controlled unknown-field rejection through policy.
- [ ] Add `VeniceClient::chat_completion`.
- [ ] Add upstream key-pool repository.
- [ ] Add simple upstream key selector.
- [ ] Add upstream secret resolution path.
- [ ] Add `POST /v1/chat/completions` for non-streaming requests.
- [ ] Add OpenAI-style error mapping.
- [ ] Write usage metadata without prompt or completion text.
- [ ] Test mock Venice success.
- [ ] Test upstream timeout, `429`, `503`, malformed JSON, and safe secret handling in errors.

## Milestone 2: Auth, Admin, And Policy

- [ ] Add `gateway_api_keys` migration.
- [ ] Add `admin_users`, `admin_roles`, and `admin_audit_events` migrations.
- [ ] Add `venice_api_keys` key-pool migration with secret storage metadata.
- [ ] Add API key generation with at least 256 bits of random secret material.
- [ ] Store downstream API key hashes with Argon2.
- [ ] Store only a non-secret key prefix for lookup.
- [ ] Add constant-time secret verification.
- [ ] Add gateway key auth extractor.
- [ ] Add admin service functions for create, revoke, rotate, and inspect.
- [ ] Decide and implement the first admin surface: CLI, internal HTTP API, or both.
- [ ] Enforce database-backed admin role checks.
- [ ] Write admin audit events for key and policy changes.
- [ ] Add emergency revoke for one downstream key.
- [ ] Add emergency revoke for all keys under an owner/account.
- [ ] Add emergency disable for one upstream Venice key.
- [ ] Add emergency disable for the full upstream Venice key pool.
- [ ] Add key-policy cache with version-based invalidation.
- [ ] Add per-key model restrictions with default access to all discovered Venice text models.
- [ ] Add Venice model fetch/cache for `/models?type=text`.
- [ ] Validate stored per-key model permissions against discovered models.
- [ ] Add Venice extension allowlist policy.
- [ ] Add request validation.
- [ ] Test missing, bad, revoked, and newly issued keys.
- [ ] Test admin role checks and admin audit event writes.
- [ ] Test emergency revoke without process restart.
- [ ] Test model allowed by default and denied by per-key restriction.
- [ ] Test policy cache invalidation.

## Milestone 3: Streaming

- [ ] Add `VeniceClient::chat_completion_stream`.
- [ ] Add SSE proxy response body.
- [ ] Preserve OpenAI-compatible SSE framing.
- [ ] Validate chunk shapes from captured fixtures.
- [ ] Add stream idle timeout.
- [ ] Propagate client disconnect cancellation.
- [ ] Record usage only when Venice reliably provides it.
- [ ] Avoid logging streamed token content.
- [ ] Test fixture replay.
- [ ] Test successful streaming proxy.
- [ ] Test client disconnect.
- [ ] Test upstream stream error before first chunk.
- [ ] Test upstream stream error after partial chunks.

## Milestone 4: Limits And Resilience

- [ ] Add per-key request-per-minute limit.
- [ ] Add per-key concurrent stream limit.
- [ ] Add global upstream concurrency limit.
- [ ] Add separate non-streaming, model-discovery, and stream idle timeout budgets.
- [ ] Add model discovery retry policy.
- [ ] Add Venice circuit breaker or adaptive concurrency limiter.
- [ ] Add tracing-derived operational cache metrics.
- [ ] Add safe handling for Venice `429`, `503`, and `504`.
- [ ] Keep token-per-minute limiting deferred until usage data is reliable.
- [ ] Add usage event writes with degraded-DB behavior.
- [ ] Test rate limit exceeded.
- [ ] Test stream concurrency exceeded.
- [ ] Test global concurrency exceeded.
- [ ] Test circuit breaker opens and recovers.
- [ ] Test degraded Postgres fails closed for auth/policy lookup.
- [ ] Test degraded Postgres does not leak prompt or panic during usage writes.

## Milestone 5: Models API

- [ ] Add `GET /v1/models`.
- [ ] Filter returned models by gateway key policy.
- [ ] Add optional compatibility mapping support.
- [ ] Return only models the caller may use.
- [ ] Test all discovered text models visible by default.
- [ ] Test per-key restricted model list.
- [ ] Test model discovery failure with stale cache.

## Milestone 5.5: Optional Exact Response Cache

- [ ] Keep response caching disabled unless explicitly enabled per key/account.
- [ ] Add canonical request hashing.
- [ ] Scope cache entries by downstream account or key.
- [ ] Store no plaintext prompts in cache indexes.
- [ ] Encrypt response bodies or use equivalent protected storage.
- [ ] Bypass cache for tools, files, multimodal inputs, web search, web scraping, and side-effectful requests.
- [ ] Populate streaming cache only after a later explicit streaming-cache milestone.
- [ ] Add `x-gateway-cache` header for hits if desired.
- [ ] Test hit, miss, bypass, TTL expiry, and invalidation behavior.

## Milestone 6: Production Operations

- [ ] Add OTLP trace export.
- [ ] Add OTLP metric export derived from spans/events.
- [ ] Add optional Prometheus `/metrics` only if deployment needs scraping.
- [ ] Add Dockerfile.
- [ ] Add container health checks.
- [ ] Add CI commands for format, clippy, tests, audit, and container build.
- [ ] Add dependency audit and container scanning.
- [ ] Add database backup and restore documentation.
- [ ] Add migration runbook and rollback notes.
- [ ] Add retention policy commands or documented jobs.
- [ ] Add deployment examples.
- [ ] Add live smoke test opt-in.

## Always-On Guardrails

- [ ] Do not log prompt or completion text.
- [ ] Do not accept caller-provided Venice credentials.
- [ ] Do not add non-Venice upstream providers.
- [ ] Do not implement response caching before Milestone 5.5.
- [ ] Keep Venice-specific extensions policy-gated.
- [ ] Keep admin operations separate from public OpenAI-compatible routes.
- [ ] Require database-backed admin roles for admin operations.
- [ ] Preserve emergency revoke paths.
- [ ] Use production-safe upstream key secret resolution.
- [ ] Keep plaintext upstream keys local-bootstrap only.
- [ ] Add migration and readiness behavior for every schema-affecting change.
