# 05: OpenAI And Venice Request Flow

## Public Chat Endpoint

Initial endpoint:

```text
POST /v1/chat/completions
```

Request flow:

1. Extract or create `x-request-id`.
2. Enforce body size via `DefaultBodyLimit` or `RequestBodyLimitLayer`.
3. Parse JSON into accepted OpenAI-compatible request type.
4. Authenticate downstream gateway API key.
5. Load key policy from `KeyPolicyCache`, falling back to Postgres.
6. Validate fields, model permission, streaming permission, and Venice extension policy.
7. Acquire per-key and global concurrency/rate-limit permits.
8. Select an enabled healthy Venice key from the Postgres-backed key pool.
9. Resolve the upstream secret through `UpstreamSecretResolver`.
10. Send the request through `VeniceClient`.
11. Normalize response into OpenAI-compatible JSON or SSE.
12. Record structured span fields/events and usage metadata.
13. Update downstream key last-used and upstream key health metadata asynchronously when safe.

## Initial OpenAI Types

Implement only the fields needed for the milestones:

```rust
pub struct ChatCompletionRequest {
    pub model: String,
    pub messages: Vec<ChatMessage>,
    pub stream: Option<bool>,
    pub temperature: Option<f32>,
    pub top_p: Option<f32>,
    pub max_tokens: Option<u32>,
    pub stream_options: Option<StreamOptions>,
    pub venice_parameters: Option<serde_json::Value>,
}
```

Out of scope initially:

- `tools`
- `tool_choice`
- multimodal message parts
- files
- images
- audio
- video

Use `#[serde(deny_unknown_fields)]` only after the accepted field list is stable. During the wire-compatibility spike, parse unknown fields into a map and reject them through policy so errors are controlled.

## Venice Client

`VeniceClient` wraps `reqwest::Client`.

Responsibilities:

- Build upstream URLs relative to `VENICE_BASE_URL`.
- Attach selected upstream key as `Authorization: Bearer ...`.
- Set request IDs where useful.
- Apply separate timeouts:
  - connect timeout
  - model discovery timeout
  - non-streaming completion timeout
  - streaming idle timeout
- Map upstream status codes to `GatewayError`.
- Keep retry logic narrow.

Retry policy:

- Retry model discovery on transient transport errors and `5xx`.
- Do not retry chat completions unless proven safe before bytes are sent.
- Never retry a stream after bytes have been emitted.

## Error Model

Use a single gateway error type and return OpenAI-style JSON.

```rust
pub enum GatewayError {
    Unauthorized,
    Forbidden { code: &'static str, message: String },
    InvalidRequest { code: &'static str, param: Option<String>, message: String },
    RateLimited,
    UpstreamTimeout,
    UpstreamUnavailable,
    BadUpstreamResponse,
    Internal(anyhow::Error),
}
```

Response shape:

```json
{
  "error": {
    "message": "...",
    "type": "invalid_request_error",
    "param": "model",
    "code": "model_not_allowed"
  }
}
```

Do not leak raw Venice error bodies unless explicitly sanitized.

## Model Discovery

Implement Venice `GET /models?type=text`.

Runtime behavior:

- On readiness, verify Venice is reachable if at least one upstream key is configured.
- Cache model catalog in memory with a short TTL.
- Persist the latest model snapshot in Postgres if useful for readiness diagnostics.
- Default policy allows all discovered text models.
- Per-key restrictions are checked against discovered model IDs.

Public `GET /v1/models` can come later, but the model discovery client and cache are needed earlier for policy.

## Streaming

Implement streaming after the Venice wire-compatibility spike.

Use `reqwest::Response::bytes_stream()` and convert upstream bytes into an Axum streaming body or SSE-compatible response.

Requirements:

- Preserve OpenAI-compatible SSE framing.
- Validate allowed chunk shapes from captured fixtures.
- Propagate client disconnect cancellation.
- Enforce stream idle timeout.
- Do not buffer the full response.
- Do not log streamed content.
- Do not cache partial streams.

Test streaming with fixture replay before relying on live Venice behavior.

## Venice Wire Compatibility Spike

Add a gated command:

```text
cargo run --bin gateway-admin -- venice-spike
```

The command should:

- read upstream keys from `VENICE_API_KEYS` or the key-pool table
- call `/models?type=text`
- call `/chat/completions` non-streaming
- call `/chat/completions` streaming
- save sanitized raw fixtures under `fixtures/venice/`

Do not commit secrets or prompt-sensitive data.
