# 03: Database Schema

Use Postgres from the start. Keep migrations checked in under `migrations/`.

## `gateway_api_keys`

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

## `admin_users`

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

## `admin_roles`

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

## `admin_audit_events`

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

Audit every admin action with actor ID, action, target, request ID, timestamp, and outcome.

## `venice_api_keys`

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

`secret_storage_mode` should distinguish:

- `secret_ref`
- `envelope_encrypted`
- `local_bootstrap`

Production must use `secret_ref` or `envelope_encrypted`.

## `usage_events`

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

## `model_catalog_cache`

Optional persistent snapshot of Venice model metadata.

Columns:

- `model_id text primary key`
- `model_type text not null`
- `raw_json jsonb not null`
- `fetched_at timestamptz not null`
- `expires_at timestamptz not null`

## `response_cache_entries`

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

## Migration Rules

- Prefer backwards-compatible expand, deploy, backfill, contract migrations.
- Document rollback for non-trivial migrations.
- Test migration application against Docker Compose Postgres.
- Readiness fails when required migrations are missing.
- Never add schema that requires storing prompt or completion text by default.
