# Chunked Rust Plan

This folder splits `../RUST_PLAN.md` into smaller implementation documents so future sessions can load only the section needed for the current milestone.

Start with:

- `TODOS.md`: implementation checklist across all milestones.

Then load only the relevant chunk:

- `00-overview.md`: purpose, guardrails, and current repo state.
- `01-stack-and-layout.md`: Rust stack and proposed file layout.
- `02-settings-state.md`: typed settings and shared application state.
- `03-database-schema.md`: Postgres schema and migration expectations.
- `04-auth-admin-secrets.md`: downstream auth, admin roles, emergency revoke, and upstream secret handling.
- `05-openai-venice-flow.md`: OpenAI-compatible request flow, Venice client, and streaming.
- `06-caching-rate-limits.md`: operational caches, deferred response cache, and resource controls.
- `07-observability.md`: `tracing`-first OTEL/GenAI semantic convention plan.
- `08-local-dev-and-ops.md`: Docker Compose, database operations, CI, and deployment.
- `09-milestones.md`: milestone-by-milestone execution plan.
- `10-initial-schema.sql`: draft refined Postgres schema SQL for future migrations.

Keep `../RUST_PLAN.md` as the source overview. If any chunk changes materially, update the source overview or note the divergence clearly.
