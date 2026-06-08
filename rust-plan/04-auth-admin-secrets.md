# 04: Auth, Admin, And Secrets

## Downstream API Keys

Downstream API keys are issued by the gateway.

Suggested key format:

```text
lgv_<key_id_prefix>_<secret>
```

Implementation requirements:

- Generate at least 256 bits of random secret material.
- Store only an Argon2 hash.
- Store a short non-secret `key_prefix` for lookup.
- Use constant-time comparison for verification.
- Reveal plaintext only once.
- Rotate or revoke without process restart.

## Admin Surface

The first admin surface is still open:

- `gateway-admin` CLI
- internal admin HTTP API
- both

Keep admin operations behind service functions that either surface can call. Do not let the admin-surface choice leak into core auth logic.

## Database-Backed Roles

Admin permissions are database-backed, not config-backed.

Initial roles:

- `viewer`: inspect non-sensitive metadata and health.
- `key_admin`: issue, revoke, rotate, and inspect downstream gateway keys.
- `upstream_key_admin`: manage upstream Venice key-pool records.
- `policy_admin`: change model permissions, rate-limit tiers, and Venice extension permissions.
- `owner`: all admin permissions, including emergency revoke.

Admin service functions should:

1. load the admin identity
2. verify the required role
3. execute the requested change in a transaction
4. increment affected policy versions
5. write an `admin_audit_events` row
6. trigger cache invalidation through version changes or invalidation markers

`ADMIN_BOOTSTRAP_TOKEN` can create or recover the first `owner`, but must not bypass role checks during normal operation.

## Emergency Revoke

Emergency revoke is production-critical.

Support:

- revoke one downstream gateway key
- revoke all downstream keys for an owner/account
- disable one upstream Venice key
- disable the full upstream Venice key pool

Requirements:

- set dedicated emergency timestamp columns
- invalidate policy caches immediately
- make revoked credentials fail without process restart
- emit high-severity audit events
- keep public OpenAI-compatible routes separate from emergency admin operations

## Upstream Key Pool

Repository and selector traits:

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

Start with least-recently-used among enabled healthy keys. Add priority/weight behavior once multiple keys exist.

## Upstream Secret Resolution

Resolve upstream secrets through an abstraction:

```rust
pub trait UpstreamSecretResolver {
    async fn resolve(&self, record: &VeniceKeyRecord) -> Result<SecretString, SecretError>;
}
```

Implementations:

- `SecretRefResolver` for production secret-manager references.
- `EnvelopeEncryptionResolver` for encrypted key material stored in Postgres.
- `LocalBootstrapResolver` only for local development seeding.

## Envelope Encryption

Production upstream key storage must use secret-manager references or envelope encryption.

Requirements:

- Prefer secret-manager references when available.
- If storing encrypted key material in Postgres, use envelope encryption.
- A data-encryption key encrypts the Venice key.
- A key-encryption key from KMS or a trusted secret manager wraps the data key.
- Store key-version metadata for re-encryption during rotation.
- Decrypt only immediately before an upstream Venice request.
- Keep decrypted values in `SecretString`.
- Avoid long-lived caches of decrypted keys.
- Do not log decrypted keys, ciphertext, nonces, secret refs, or key material.
- Production startup must fail if upstream keys use `local_bootstrap` storage.

Local Docker Compose may use plaintext only as bootstrap input that seeds the key-pool table. Runtime selection should still use the key-pool and secret-resolution path.
