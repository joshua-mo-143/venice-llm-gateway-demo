# 02: Settings And App State

## Settings Philosophy

Keep service behavior in typed code defaults. Use environment variables only for deployment-specific values and secrets.

Do not introduce a general config file unless a later deployment need is clear.

## Initial Settings Shape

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

## Required Environment Variables

- `DATABASE_URL`
- `ADMIN_BOOTSTRAP_TOKEN`

`ADMIN_BOOTSTRAP_TOKEN` is only for creating or recovering the first admin identity. It must not become a permanent bypass around database-backed roles.

## Optional Environment Variables

- `HOST`, default `0.0.0.0`
- `PORT`, default `8080`
- `RUST_LOG`, default `info`
- `VENICE_BASE_URL`, default `https://api.venice.ai/api/v1`
- `VENICE_API_KEYS`, bootstrap-only convenience for local setup or first deployment
- `KEY_ENCRYPTION_KEY_REF`, production reference for envelope encryption or secret-manager-backed upstream keys

## In-App Defaults

Defaults should cover:

- request body limits
- shutdown grace period
- Venice connect timeout
- Venice model-discovery timeout
- Venice non-streaming timeout
- Venice stream idle timeout
- circuit breaker thresholds
- operational cache TTLs
- default model policy: allow all discovered Venice text models
- default per-key rate limit tier
- default streaming permission

## Database Settings

`DatabaseSettings` should include:

- `max_connections`
- `min_connections`
- `acquire_timeout_ms`
- `idle_timeout_ms`
- `max_lifetime_ms`
- `query_timeout_ms`
- `require_migrations_current`

Readiness should fail if required migrations are missing. Liveness should not fail solely because Postgres is temporarily unavailable.

## App State

Use explicit shared state:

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

Handlers should receive `State<AppState>` and call narrow service/repository objects.

## Startup Checks

On startup:

- parse settings and fail fast on invalid environment values
- initialize tracing
- initialize Postgres pool
- verify migration state when required
- initialize Venice client
- initialize caches and limiters

Readiness should verify:

- Postgres connectivity
- pool acquisition within timeout
- required migrations are applied
- at least one enabled upstream key exists unless booted in setup mode

Health behavior:

- `/healthz`: process is alive
- `/readyz`: dependencies and migration state are usable
