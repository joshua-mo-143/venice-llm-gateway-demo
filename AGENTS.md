# Agent Guidance

## Project Context

This repository is for `llm-gateway-venice`, a production-grade Rust LLM gateway. It exposes an OpenAI-compatible API to downstream callers and uses Venice as the sole upstream LLM provider.

Read these files before making non-trivial changes:

- `PLAN.md`: product and operational plan.
- `RUST_PLAN.md`: technical Rust implementation plan.
- `rust-plan/TODOS.md`: incremental implementation checklist.
- `rust-plan/*.md`: chunked Rust plan sections. Prefer loading only the relevant chunk instead of the full `RUST_PLAN.md`.

The current repository may start small, but the intended destination is production. Act accordingly.

## Production Mindset

- Treat every change as if it may eventually handle real user traffic, real API keys, and sensitive prompt data.
- Prefer small, testable steps that preserve a clear path to production.
- Do not add shortcuts that would be hard to unwind later, especially around auth, secrets, logging, database schema, or request handling.
- Keep behavior explicit. Avoid hidden fallbacks, silent best-effort behavior, or broad passthroughs unless the plan calls for them.
- If a requirement is unresolved, document the decision point rather than guessing.

## Architecture Commitments

- Rust is the implementation language.
- Venice is the only upstream provider. Do not add multi-provider abstractions or fallback vendors.
- Postgres is the planned shared store from the start.
- Local development should use Docker Compose with Postgres.
- The gateway issues its own downstream API keys.
- Upstream Venice credentials belong in a Postgres-backed key pool or secure secret reference, never in caller requests.
- Admin permissions are database-backed roles per user/account, not static config.
- Default model policy is to allow all discovered Venice text models, then constrain per downstream key/account.
- Response caching is deferred and must remain opt-in when implemented.

## Security Rules

- Never log prompt text, completion text, downstream API key secrets, or Venice API keys.
- Store only hashes of downstream gateway API keys.
- Reveal generated downstream key secrets only once.
- Use constant-time comparison for secret verification.
- Keep admin operations separate from public OpenAI-compatible routes.
- Require database-backed admin roles for key issuance, revocation, upstream key management, and policy changes.
- Preserve emergency revoke paths for downstream keys, owner/account keys, individual upstream Venice keys, and the full upstream key pool.
- Treat `VENICE_API_KEYS` as bootstrap-only, not the runtime key selection mechanism.
- Production upstream key storage must use secret-manager references or envelope encryption. Plaintext is local-bootstrap only.
- Do not log encrypted key blobs, secret-manager references at high cardinality, decrypted secrets, or key material.

## Implementation Guidance

- Follow `RUST_PLAN.md` for module layout, crate choices, database schema, and milestone order.
- Keep Axum handlers thin; put business behavior in services, repositories, clients, and policy modules.
- Use typed settings with in-app defaults and environment overrides only for deployment-specific values.
- Use structured errors that return OpenAI-style error JSON.
- Use `tracing` as the canonical observability API from the beginning.
- Follow the `rig-core` style for observability: structured spans/events with OpenTelemetry GenAI semantic-convention fields such as `gen_ai.operation.name`, `gen_ai.provider.name`, `gen_ai.request.model`, `gen_ai.response.model`, and `gen_ai.usage.*`.
- Predeclare span fields with `tracing::field::Empty` when values are only known after Venice responds, then record them onto the current span.
- Do not record `gen_ai.input.messages`, `gen_ai.output.messages`, or `gen_ai.system_instructions` in production because this gateway must not capture prompt or completion content by default.
- Prefer Postgres migrations over ad hoc schema setup.
- Treat migrations, readiness checks, connection pool settings, query timeouts, backups, restores, and retention policies as production concerns.
- Liveness should not fail solely because Postgres is temporarily unavailable; readiness should fail when Postgres or required migrations are unavailable.
- Keep operational caches short-lived and invalidatable.

## Testing Expectations

- Add focused tests for new behavior, especially auth, policy, Venice response mapping, database repositories, and streaming.
- Use mock Venice servers for integration tests.
- Gate live Venice smoke tests behind explicit environment variables.
- Run formatting, clippy, and tests before considering implementation work complete when practical.

## Non-Goals To Preserve

- No additional upstream LLM providers.
- No prompt management, RAG, vector storage, or agent orchestration.
- No semantic response caching in the initial implementation.
- No tool/function calling until Venice streaming compatibility for tool-call chunks is explicitly validated.
- No persistence of full prompt or response bodies by default.
