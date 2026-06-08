# 07: Observability

Use `tracing` as the canonical instrumentation API.

Follow the concrete `rig-core` style:

- provider calls run inside named `tracing` spans
- GenAI semantic convention fields are attached directly to spans
- response and usage fields are predeclared with `tracing::field::Empty`
- later provider response data records into the active span
- metrics are derived from spans/events

Do not scatter direct metric increments through handlers and services unless there is no reasonable span/event representation.

## Crate Structure

`observability::tracing` should:

- initialize `tracing_subscriber`
- configure fmt output for local development
- install an OpenTelemetry layer when OTLP export is configured
- apply `EnvFilter`

`observability::otel` should:

- configure OTLP exporters
- set service resource attributes:
  - `service.name`
  - `service.version`
  - `deployment.environment`
- own shutdown/flushing behavior

`observability::fields` should centralize field names.

## Subscriber Shape

Use the same shape as the rig examples:

```rust
let exporter = opentelemetry_otlp::SpanExporter::builder()
    .with_http()
    .with_protocol(opentelemetry_otlp::Protocol::HttpBinary)
    .build()?;

let provider = opentelemetry_sdk::trace::SdkTracerProvider::builder()
    .with_batch_exporter(exporter)
    .with_resource(resource)
    .build();

let otel_layer = tracing_opentelemetry::layer().with_tracer(tracer);
tracing_subscriber::registry()
    .with(filter_layer)
    .with(fmt_layer)
    .with(otel_layer)
    .init();
```

## HTTP And Gateway Spans

Create a root request span from `tower_http::trace::TraceLayer` or an equivalent custom layer.

Root HTTP span fields should use OTEL semantic conventions where possible:

- `http.request.method`
- `url.path`
- `url.query`
- `http.response.status_code`
- `network.protocol.name`
- `network.protocol.version`
- `server.address`
- `server.port`
- `user_agent.original`
- `client.address`
- `error.type`

Gateway-specific fields:

- `llm.gateway.request_id`
- `llm.gateway.key_id`
- `llm.gateway.route`
- `llm.request.stream`
- `llm.request.max_tokens`
- `llm.upstream.key_id`
- `llm.upstream.status_code`
- `llm.upstream.retry_count`
- `llm.cache.kind`
- `llm.cache.hit`
- `llm.error.code`

Child spans:

- `gateway.auth`
- `gateway.policy`
- `gateway.rate_limit`
- `gateway.store`
- `gateway.cache`
- `venice.http`
- `venice.stream`

## GenAI Span Fields

For Venice chat completions:

```rust
let span = tracing::info_span!(
    target: "llm_gateway_venice::completions",
    "chat",
    gen_ai.operation.name = "chat",
    gen_ai.provider.name = "venice",
    gen_ai.request.model = %request.model,
    gen_ai.response.id = tracing::field::Empty,
    gen_ai.response.model = tracing::field::Empty,
    gen_ai.response.finish_reasons = tracing::field::Empty,
    gen_ai.usage.input_tokens = tracing::field::Empty,
    gen_ai.usage.output_tokens = tracing::field::Empty,
    gen_ai.usage.cache_read.input_tokens = tracing::field::Empty,
    gen_ai.usage.cache_creation.input_tokens = tracing::field::Empty,
    gen_ai.usage.reasoning_tokens = tracing::field::Empty,
    llm.gateway.request_id = %request_id,
    llm.gateway.key_id = %gateway_key_id,
    llm.upstream.key_id = tracing::field::Empty,
);
```

For streaming, use:

- span name `chat_streaming`
- `gen_ai.operation.name = "chat_streaming"`

Add a helper trait similar to `rig_core::telemetry::SpanCombinator`:

```rust
pub trait GenAiSpanExt {
    fn record_token_usage(&self, usage: &Usage);
    fn record_response_metadata(&self, response: &ChatCompletionResponse);
    fn record_finish_reasons(&self, reasons: &[String]);
}
```

Use `tracing::Span::current().record(...)` after Venice responds.

## Privacy

Never include prompt or completion text in:

- span fields
- events
- logs
- metrics
- usage rows

Do not record these in production:

- `gen_ai.input.messages`
- `gen_ai.output.messages`
- `gen_ai.system_instructions`

They exist in `rig-core`, but this gateway has a stricter privacy posture.

## Derived Metrics

Derive metrics from spans/events for:

- request count and duration by route, status, model, and downstream key tier
- upstream Venice request count and duration
- rate-limit rejections
- active streams
- upstream errors
- token counts when Venice returns usage
- cache hits, misses, bypasses, stale entries, and invalidations

Prefer OTLP metric export. Add Prometheus `/metrics` only if deployment needs scrape compatibility.
