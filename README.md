# avant-alumna

An idiomatic [Avant](https://github.com/avant-lang/avant) backend framework for building HTTP + WebSocket service APIs with schemas, composable rule pipelines, pluggable storage adapters, and zero external dependencies.

Designed from the ground up around Avant's concurrency and type system (`const class` thread-safe services, closure-erased ports, value-struct errors, and typed `:name` enum shorthand), `avant-alumna` brings the Alumna service architecture to Avant `v0.60.0+`.

## Highlights

- **Service-first architecture**: Mount uniform CRUD services (`find`, `get`, `create`, `update`, `patch`, `remove`) over both REST HTTP and WebSocket JSON-RPC from a single `const class App`.
- **Idiomatic `:name` enum shorthand**: Expressive, compile-time-checked options throughout (`on: :write`, `format: :email`, `same_site: :lax`, `trust_proxies(:list, ...)`, `ctx.call("/users", :get, id: uid)`).
- **Schema & validation**: Fluent `Schema.builder()` with precomputed `unique_fields`/`indexed_fields`, nested objects and arrays, `read_only`, `required_on`, custom formats, and built-in zero-allocation validators (`:email`, `:uuid`, `:url`, `:object_id`).
- **Pre-compiled rule pipelines**: App and service `before`, `after`, `after_commit`, and `on_error` hooks compiled once at `App.builder().build()` into flat per-method dispatch arrays with short-circuiting and error boundaries.
- **8 built-in rules**: `validate`, `timestamp`, `cors`, `logger`, `rate_limit`, `cache` (generation-invalidated with `set_nx`), `Session` (cookie auth with rotation and `SameSite`), and `jwt_rule` (HS256 encode/verify with `exp`/`nbf`/`iss`/`aud`).
- **Dual wire codecs**: `std.json` (yyjson) and a pure-Avant MessagePack encoder/decoder with OOM pre-allocation guards and automatic `Content-Type`/`Accept` negotiation.
- **Pluggable adapters**: Thread-safe `MemoryAdapter` (MessagePack-serialized inside `sync.Mutex`) and `SqliteAdapter` (vendored `std.sqlite` with WAL mode), verified by a shared `run_adapter_suite` compliance harness.
- **Real-time & background jobs**: Arbitrary-path WebSocket RPC with handshake header auth, `MemoryConnections` topic fan-out outside locks, RFC 7239 / `X-Forwarded-For` IPv4+IPv6 CIDR proxy trust, `MemoryMailer` with CRLF injection guards, and interruptible `App.every` periodic jobs.
- **In-process testing toolkit**: `AppClient`, `SocketClient`, `build_ctx`, `run_rule`, and `run_adapter_suite` for fast, deterministic tests without binding a port.

## Quick Start

```avant
import app { App, ServiceBuilder }
import core.types { AnyData }
import rule.builtin
import schema.schema { Schema }
import std.http

pub fn main {
  msg_schema = Schema.builder()
    .str("text", min_length: 1, max_length: 280)
    .str("author", required: false, default_fn: (): AnyData { "anonymous" })
    .build()

  my_app = App.builder()
    .before(builtin.cors(origins: ["*"]), on: :all)
    .before(builtin.cors(origins: ["*"]), on: :options)
    .use_memory("/messages", schema: msg_schema, setup: (sb: ServiceBuilder) {
      sb.before(builtin.validate(msg_schema), on: :write)
      sb.before(builtin.timestamp(["updated_at"]), on: :write)
      sb.before(builtin.timestamp(["created_at"]), on: :create)
    })
    .build()

  if srv = http.listen(3000, host: "127.0.0.1") {
    _ = my_app.mount_server(srv)
    print("Listening on http://127.0.0.1:3000/messages")
    srv.serve()
  } else e {
    print("listen failed: ${e.message}")
  }
}
```

See `examples/` for complete working applications:

- `examples/messages.av` — Validation, timestamps, CORS, and live HTTP + WebSocket server.
- `examples/user_posts.av` — Multi-service app with SQLite persistence and inter-service `ctx.call`.
- `examples/jwt.av` — HS256 JWT authentication, rate limiting, and response caching.
- `examples/session.av` — Cookie-based sessions with `same_site: :lax` and `HttpOnly`.

## Performance (`avant compile --release`, Avant `v0.60.0`)

Measured with `wrk -t4 -c64 -d5s` against a `/messages` service backed by `MemoryAdapter` with schema validation on write (10 pre-seeded records):

| Metric | Value |
| --- | --- |
| Release binary size | 1.4 MB (zero external deps) |
| Release compile time | 4.63 s |
| Cold RSS | 4.2 MB |
| `GET /messages` throughput | 93,779 req/s (669 µs avg, 11.9 MB RSS) |
| `POST /messages` throughput | 41,333 req/s (2.24 ms avg, 49.4 MB peak RSS after 207k inserts) |

## Running Tests

```bash
avant test
avant test --coverage
```

## License

MIT — see [LICENSE](LICENSE).
