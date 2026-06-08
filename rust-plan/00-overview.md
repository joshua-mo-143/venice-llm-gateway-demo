# 00: Overview

## Purpose

Build `llm-gateway-venice`, a production-grade Rust LLM gateway that exposes an OpenAI-compatible API and uses Venice as the sole upstream provider.

The gateway:

- stores runtime state in Postgres
- manages a small upstream Venice key pool
- issues downstream gateway API keys
- supports non-streaming and streaming chat completions
- uses `tracing`-first observability
- avoids prompt and completion persistence by default

## Current Repo State

The repo currently starts as a minimal Rust binary crate:

```text
Cargo.toml
src/main.rs
```

Grow it deliberately from a small server foundation into a production service.

## Initial Decisions

- Rust implementation.
- Venice is the only upstream provider.
- Postgres from the start.
- Docker Compose for local development.
- Default model policy allows all discovered Venice text models.
- Per-key restrictions constrain downstream access.
- Upstream Venice credentials live in a Postgres-backed key pool with secret-manager references or envelope encryption.
- Response caching is deferred and opt-in only.
- Admin surface is undecided, but admin permissions must be database-backed roles.

## Guardrails

- Do not log prompt text or completion text.
- Do not accept caller-provided Venice credentials.
- Do not add provider fallback or multi-provider routing.
- Keep public OpenAI-compatible routes separate from admin operations.
- Require database-backed admin roles for admin operations.
- Preserve emergency revoke paths.
- Keep Venice-specific extensions policy-gated.
- Treat `VENICE_API_KEYS` as local/bootstrap input only.

## Chunk Map

- `01-stack-and-layout.md`: crate stack and module layout.
- `02-settings-state.md`: settings and shared app state.
- `03-database-schema.md`: Postgres schema.
- `04-auth-admin-secrets.md`: key issuance, roles, emergency revoke, upstream key encryption.
- `05-openai-venice-flow.md`: request flow, Venice client, streaming.
- `06-caching-rate-limits.md`: caches and resource controls.
- `07-observability.md`: `tracing` and OTEL/GenAI fields.
- `08-local-dev-and-ops.md`: Docker Compose, database operations, CI, deployment.
- `09-milestones.md`: milestone execution sequence.
