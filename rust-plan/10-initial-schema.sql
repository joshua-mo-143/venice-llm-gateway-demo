-- Draft initial Postgres schema for llm-gateway-venice.
-- This is planning material, not yet an applied migration.
--
-- Design goals:
-- - Venice is the only upstream provider.
-- - Downstream callers use gateway-issued API keys.
-- - Admin permissions are database-backed roles.
-- - Emergency revoke is represented durably.
-- - Upstream Venice secrets use secret-manager refs or envelope encryption in production.
-- - Prompt and completion text are not stored by default.

create extension if not exists pgcrypto;

create table accounts (
    id uuid primary key default gen_random_uuid(),
    display_name text not null,
    status text not null default 'active'
        check (status in ('active', 'suspended', 'emergency_revoked')),
    default_rate_limit_tier text not null default 'default',
    allow_streaming boolean not null default true,
    allow_venice_extensions boolean not null default false,
    allow_response_cache boolean not null default false,
    policy_version bigint not null default 1,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    suspended_at timestamptz,
    emergency_revoked_at timestamptz
);

create table rate_limit_tiers (
    name text primary key,
    requests_per_minute integer not null check (requests_per_minute > 0),
    concurrent_requests integer not null check (concurrent_requests > 0),
    concurrent_streams integer not null check (concurrent_streams >= 0),
    request_body_limit_bytes integer not null check (request_body_limit_bytes > 0),
    max_messages_per_request integer not null check (max_messages_per_request > 0),
    max_content_bytes_per_message integer not null check (max_content_bytes_per_message > 0),
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now()
);

insert into rate_limit_tiers (
    name,
    requests_per_minute,
    concurrent_requests,
    concurrent_streams,
    request_body_limit_bytes,
    max_messages_per_request,
    max_content_bytes_per_message
) values (
    'default',
    60,
    10,
    5,
    1048576,
    128,
    262144
) on conflict (name) do nothing;

alter table accounts
    add constraint accounts_default_rate_limit_tier_fkey
    foreign key (default_rate_limit_tier) references rate_limit_tiers(name);

create table gateway_api_keys (
    id uuid primary key default gen_random_uuid(),
    account_id uuid not null references accounts(id),
    key_prefix text not null unique,
    secret_hash text not null,
    display_name text not null,
    enabled boolean not null default true,
    rate_limit_tier text not null default 'default' references rate_limit_tiers(name),
    allow_streaming boolean,
    allow_venice_extensions boolean,
    allow_response_cache boolean,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    last_used_at timestamptz,
    rotated_at timestamptz,
    revoked_at timestamptz,
    emergency_revoked_at timestamptz,
    created_by_admin_user_id uuid,
    revoked_by_admin_user_id uuid,
    policy_version bigint not null default 1,
    check (char_length(key_prefix) >= 8)
);

create index gateway_api_keys_account_id_idx
    on gateway_api_keys (account_id);

create index gateway_api_keys_active_lookup_idx
    on gateway_api_keys (key_prefix)
    where enabled = true and revoked_at is null and emergency_revoked_at is null;

create table gateway_key_model_permissions (
    gateway_key_id uuid not null references gateway_api_keys(id) on delete cascade,
    model_id text not null,
    allowed boolean not null default true,
    created_at timestamptz not null default now(),
    created_by_admin_user_id uuid,
    primary key (gateway_key_id, model_id)
);

create index gateway_key_model_permissions_model_id_idx
    on gateway_key_model_permissions (model_id);

create table account_model_permissions (
    account_id uuid not null references accounts(id) on delete cascade,
    model_id text not null,
    allowed boolean not null default true,
    created_at timestamptz not null default now(),
    created_by_admin_user_id uuid,
    primary key (account_id, model_id)
);

create index account_model_permissions_model_id_idx
    on account_model_permissions (model_id);

create table admin_users (
    id uuid primary key default gen_random_uuid(),
    external_subject text unique,
    display_name text not null,
    enabled boolean not null default true,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    last_seen_at timestamptz,
    revoked_at timestamptz
);

create table admin_roles (
    id uuid primary key default gen_random_uuid(),
    admin_user_id uuid not null references admin_users(id) on delete cascade,
    role text not null check (
        role in ('viewer', 'key_admin', 'upstream_key_admin', 'policy_admin', 'owner')
    ),
    scope_type text not null default 'global'
        check (scope_type in ('global', 'account')),
    scope_id uuid,
    created_at timestamptz not null default now(),
    created_by uuid references admin_users(id),
    check (
        (scope_type = 'global' and scope_id is null)
        or (scope_type = 'account' and scope_id is not null)
    )
);

create unique index admin_roles_global_unique_idx
    on admin_roles (admin_user_id, role)
    where scope_type = 'global' and scope_id is null;

create unique index admin_roles_account_unique_idx
    on admin_roles (admin_user_id, role, scope_id)
    where scope_type = 'account' and scope_id is not null;

create index admin_roles_scope_idx
    on admin_roles (scope_type, scope_id, role);

create table admin_audit_events (
    id uuid primary key default gen_random_uuid(),
    actor_admin_user_id uuid references admin_users(id),
    request_id text,
    action text not null,
    target_type text not null,
    target_id text,
    outcome text not null check (outcome in ('success', 'failure', 'denied')),
    reason text,
    metadata jsonb not null default '{}'::jsonb,
    created_at timestamptz not null default now()
);

create index admin_audit_events_created_at_idx
    on admin_audit_events (created_at desc);

create index admin_audit_events_actor_created_at_idx
    on admin_audit_events (actor_admin_user_id, created_at desc);

create index admin_audit_events_target_idx
    on admin_audit_events (target_type, target_id, created_at desc);

create table venice_api_keys (
    id uuid primary key default gen_random_uuid(),
    key_name text not null,
    secret_storage_mode text not null
        check (secret_storage_mode in ('secret_ref', 'envelope_encrypted', 'local_bootstrap')),
    secret_ref text,
    secret_ciphertext bytea,
    secret_nonce bytea,
    wrapped_dek bytea,
    encryption_algorithm text,
    key_encryption_key_ref text,
    secret_key_version text,
    aad_context jsonb not null default '{}'::jsonb,
    enabled boolean not null default true,
    priority integer not null default 100,
    weight integer not null default 1 check (weight > 0),
    health_status text not null default 'healthy'
        check (health_status in ('healthy', 'degraded', 'unhealthy', 'disabled')),
    last_used_at timestamptz,
    last_error_code text,
    last_error_at timestamptz,
    consecutive_failures integer not null default 0 check (consecutive_failures >= 0),
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    rotated_at timestamptz,
    revoked_at timestamptz,
    emergency_disabled_at timestamptz,
    created_by_admin_user_id uuid references admin_users(id),
    revoked_by_admin_user_id uuid references admin_users(id),
    check (
        (secret_storage_mode = 'secret_ref'
            and secret_ref is not null
            and secret_ciphertext is null
            and wrapped_dek is null)
        or
        (secret_storage_mode = 'envelope_encrypted'
            and secret_ref is null
            and secret_ciphertext is not null
            and secret_nonce is not null
            and wrapped_dek is not null
            and encryption_algorithm is not null
            and key_encryption_key_ref is not null)
        or
        (secret_storage_mode = 'local_bootstrap')
    )
);

create index venice_api_keys_enabled_health_idx
    on venice_api_keys (enabled, health_status, priority, last_used_at)
    where revoked_at is null and emergency_disabled_at is null;

create table emergency_actions (
    id uuid primary key default gen_random_uuid(),
    action_type text not null check (
        action_type in (
            'revoke_gateway_key',
            'revoke_account_keys',
            'disable_venice_key',
            'disable_all_venice_keys'
        )
    ),
    target_type text not null,
    target_id uuid,
    reason text,
    active boolean not null default true,
    created_at timestamptz not null default now(),
    resolved_at timestamptz,
    actor_admin_user_id uuid references admin_users(id)
);

create index emergency_actions_active_idx
    on emergency_actions (active, action_type, target_type, target_id)
    where active = true;

create table usage_events (
    id uuid primary key default gen_random_uuid(),
    request_id text not null,
    account_id uuid references accounts(id),
    gateway_key_id uuid references gateway_api_keys(id),
    venice_key_id uuid references venice_api_keys(id),
    route text not null,
    model text,
    stream boolean not null,
    status_code integer not null,
    error_code text,
    input_tokens integer check (input_tokens is null or input_tokens >= 0),
    output_tokens integer check (output_tokens is null or output_tokens >= 0),
    estimated_input_bytes integer check (estimated_input_bytes is null or estimated_input_bytes >= 0),
    estimated_output_bytes integer check (estimated_output_bytes is null or estimated_output_bytes >= 0),
    gateway_latency_ms integer check (gateway_latency_ms is null or gateway_latency_ms >= 0),
    upstream_latency_ms integer check (upstream_latency_ms is null or upstream_latency_ms >= 0),
    created_at timestamptz not null default now()
);

create index usage_events_created_at_idx
    on usage_events (created_at desc);

create index usage_events_account_created_at_idx
    on usage_events (account_id, created_at desc);

create index usage_events_gateway_key_created_at_idx
    on usage_events (gateway_key_id, created_at desc);

create index usage_events_request_id_idx
    on usage_events (request_id);

create table model_catalog_cache (
    provider text not null default 'venice',
    model_id text not null,
    model_type text not null,
    raw_json jsonb not null,
    schema_version integer not null default 1,
    fetched_at timestamptz not null default now(),
    expires_at timestamptz not null,
    primary key (provider, model_id)
);

create index model_catalog_cache_expires_at_idx
    on model_catalog_cache (expires_at);

create table response_cache_entries (
    id uuid primary key default gen_random_uuid(),
    scope_type text not null check (scope_type in ('gateway_key', 'account')),
    scope_id uuid not null,
    request_hash text not null,
    request_hash_version integer not null,
    request_schema_version integer not null,
    response_ciphertext bytea not null,
    response_nonce bytea,
    wrapped_dek bytea,
    encryption_algorithm text,
    model text not null,
    created_at timestamptz not null default now(),
    expires_at timestamptz not null,
    unique (scope_type, scope_id, request_hash, request_hash_version)
);

create index response_cache_entries_expires_at_idx
    on response_cache_entries (expires_at);

create or replace function set_updated_at()
returns trigger as $$
begin
    new.updated_at = now();
    return new;
end;
$$ language plpgsql;

create trigger accounts_set_updated_at
before update on accounts
for each row execute function set_updated_at();

create trigger rate_limit_tiers_set_updated_at
before update on rate_limit_tiers
for each row execute function set_updated_at();

create trigger gateway_api_keys_set_updated_at
before update on gateway_api_keys
for each row execute function set_updated_at();

create trigger admin_users_set_updated_at
before update on admin_users
for each row execute function set_updated_at();

create trigger venice_api_keys_set_updated_at
before update on venice_api_keys
for each row execute function set_updated_at();
