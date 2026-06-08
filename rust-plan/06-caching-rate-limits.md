# 06: Caching And Rate Limits

## Operational Caches

Implement operational caches early:

- `ModelCatalogCache`
- `KeyPolicyCache`
- upstream health/circuit-breaker state

Requirements:

- Keep TTLs short and typed in code defaults.
- Invalidate key-policy cache entries on key revocation, rotation, permission changes, and emergency revoke.
- Treat cache misses as normal and fall back to Postgres or Venice as appropriate.
- Never cache authentication failures longer than a very short negative-cache window, if at all.
- Expose tracing-derived cache hit, miss, stale, bypass, and invalidation metrics.

## Key Policy Cache

Use `policy_version` on downstream key records.

Cache entries should be tied to:

- gateway key ID
- policy version
- relevant owner/account version if owner-wide revoke exists

Increment `policy_version` on:

- key revocation
- key rotation
- emergency revoke
- model permission changes
- rate limit tier changes
- streaming permission changes
- Venice extension permission changes

## Response Cache

Response caching is deferred until Milestone 5.5.

Rules when implemented:

- Disabled unless explicitly enabled per key/account.
- Exact request matches only.
- No semantic or fuzzy matching.
- Scope entries by downstream account or key.
- Build cache keys from a canonical hash of safe request fields.
- Do not include plaintext prompts or completions in cache indexes.
- Store response bodies only if encrypted at rest or equivalently protected.
- Do not cache tools, files, multimodal inputs, web search, web scraping, or side-effectful requests.
- Do not cache errors by default.
- Do not cache partial streams.

## Initial Rate Limits

Start simple:

- per-key requests per minute
- per-key concurrent streams
- global concurrent upstream requests
- maximum request body size
- maximum messages per request
- maximum content bytes per message

Token-per-minute limits are deferred until Venice usage data is reliable.

## Replicated Deployments

Rate limits must be explicit about whether they are global or per replica.

Options:

- Postgres-backed counters for low traffic.
- Redis-compatible primitives later for higher throughput.
- Explicitly accepted per-replica limit multiplier for early deployments.

Do not accidentally claim global limits if the implementation is per-process.

## Resilience

Add:

- separate timeout budgets for model discovery, non-streaming completions, and stream idle detection
- retry policy for model discovery only
- circuit breaker or adaptive concurrency limiter for Venice failures
- safe handling for Venice `429`, `503`, and `504`

Tests:

- rate limit exceeded
- stream concurrency exceeded
- global concurrency exceeded
- circuit breaker opens after repeated Venice failures
- circuit breaker recovers
- degraded Postgres during auth/policy lookup fails closed
- degraded Postgres during usage writes does not leak prompt data or panic the request path
