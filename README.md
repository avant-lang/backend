# Alumna for Avant

Alumna is a service-oriented backend framework for [Avant](https://github.com/coghi/avant), providing a unified CRUD + action service model, typed rule pipelines, schema validation with automatic coercion and defaults, query parsing and SQLite expression-index pushdown, HTTP/WebSocket transport negotiation (JSON + MessagePack), authentication (JWT and cookie sessions), rate limiting, caching, mailers, and production server lifecycle management.

## Quick Start

Import everything you need from the single `alumna` facade, declare a `Schema`, mount a service with a trailing configuration block, and call `app.listen(...)`:

```avant
import std.time
import alumna { App, Context, Record, Schema, ServiceError, timestamp }

fn main {
  msg_schema = Schema.new()
    .str("body", required: true, min_length: 1, max_length: 500)
    .str("author", default: "anon")

  app = App.new()
    .cors(origins: ["*"])
    .logger()
    .rate_limit(100, window: time.minutes(1))
    .memory("/messages", schema: msg_schema) (s) {
      s.before(timestamp(["created_at"]), on: :create)
      s.after((ctx: Context): ServiceError? {
        ctx.http.set_header("X-Powered-By", "Alumna")
        nil
      })
    }
    .action("/health", on: :find) (ctx: Context): Record | ServiceError {
      _ = ctx
      ["status": "ok"]
    }

  _ = app.listen(8080, host: "0.0.0.0", loops: 4)
}
```

When a `schema:` is attached to a mounted service (`.memory`, `.sqlite`, or `.mount`), Alumna automatically appends the validation rule on `:create`, `:update`, and `:patch` after your service `before` rules (so auth and field-injection rules run first)—you do not need to register a separate `validate` rule manually.

## Architecture & Module Layout

The public surface is re-exported through [alumna.av](alumna.av), backed by focused internal modules under `alumna/`:

- `alumna/types.av` — `AnyData`, `Record`, `dig_*` path helpers, and deep cloning.
- `alumna/json_codec.av` & `alumna/msgpack.av` — JSON and MessagePack codecs with strict non-finite float rejection and content negotiation (`application/json` and `application/msgpack`).
- `alumna/error.av` — `ServiceError` (with HTTP status mapping), `StoreError`, `MailError`, and `BuildError` (centralized configuration validation at `app.compile()`).
- `alumna/formats.av` & `alumna/schema.av` — Built-in formats (`:email`, `:url`, `:uuid`, `:object_id`), per-field `CustomFormat`, type coercion (ISO-8601 strings to `Time`, int arrays to `Bytes`), static and dynamic defaults, `$unset` handling, and single/compound unique & index declarations.
- `alumna/context.av` — `Context` (with `pub get` read-only request metadata and typed `session_id`/`req_t0`/`cache_hit`/`cache_fgen` fields), `Method`, `Phase`, `Scope`, `Provider`, `Result` ADT, `HeadersView`, `ParamsView`, `HttpOverrides`, and `Cookie`.
- `alumna/query.av` — Query parameter parser (`$limit`, `$skip`, `$sort`, `$select`, `$ne`, `$gt`, `$gte`, `$lt`, `$lte`, `$in`, `$nin`), `max_limit` fallback, and order-invariant cache fingerprints.
- `alumna/engine.av` — Deterministic `before` -> service -> `after` -> `error` rule execution engine and inter-service `ctx.call(...)`.
- `alumna/service.av` & `alumna/sqlite.av` — `Service` abstraction (with single-method overrides `with_find`, `with_get`, `with_create`, `with_update`, `with_patch`, `with_remove`), thread-safe `MemoryService`, and persistent `SqliteService` with WAL mode, SQLite expression indexes, indexed SQL uniqueness checks, and SQL `WHERE`/`ORDER BY`/`LIMIT`/`OFFSET` pushdown.
- `alumna/rules.av` — Built-in rules: `validate`, `timestamp`, `cors`, `logger`, `rate_limit`, `cache`, `jwt_rule` (`jwt_encode`/`jwt_verify`), and `Session` (`start`/`rotate`/`stop`).
- `alumna/cache.av`, `alumna/connections.av`, `alumna/mail.av`, `alumna/trust.av` — `Cache` (`MemoryCache`), `Connections` (WebSocket room pub/sub), `Mailer` (`MemoryMailer` + `Mail` with CRLF injection guards), and CIDR-aware `X-Forwarded-For` / `Forwarded` proxy trust resolution.
- `alumna/router.av` & `alumna/app.av` — Segment-aware router (supporting root-mounted `/:id` and non-CRUD actions), fluent `App` builder, `CompiledApp` (`const class` shared safely across worker threads), and `App.listen(...)` lifecycle (TCP + optional `0600` Unix domain socket `:local` provider, `SIGINT`/`SIGTERM` graceful drain, periodic `app.every(...)` jobs, and LIFO `on_stop` hooks).
- `alumna/testing.av` — `AppClient`, `AppResponse`, `SocketClient`, `run_rule`, `build_ctx`, and `run_adapter_suite` conformance harness.

## Examples

Runnable examples live in `examples/`:

- [examples/messages.av](examples/messages.av) — Validated CRUD service with CORS, logging, and timestamp injection.
- [examples/jwt.av](examples/jwt.av) — JWT issuance via `app.action("/login")` and protected routes via `s.jwt(...)`.
- [examples/session.av](examples/session.av) — Cookie-based sessions with `Session.start`, `Session.rotate`, and `Session.stop`.
- [examples/user_posts.av](examples/user_posts.av) — Multi-service SQLite Users + Posts API with unique email, indexed `user_id`, and author attachment.

## Testing & Verification

Run the full test suite, formatting check, and example type-checker:

```sh
avant test
avant format . --check
sh tools/check-examples.sh
```

## Benchmarks

Measured on Linux x86-64 (32-core host, release build via `avant compile --release`):

### SQLite 10,000-Row Filtered + Sorted + Paginated `find`

Query: `tier=gold & score[$gte]=90000 & $sort=score:-1 & $skip=5 & $limit=10` over 10,000 rows:

| Mode | Avg Latency / Query | Relative Speed |
| --- | --- | --- |
| `SqliteService` (expression index + SQL pushdown) | `70 µs` | `1.0×` (baseline) |
| `SqliteService` (unindexed SQL pushdown) | `8,620 µs` | `123×` slower |
| In-memory full-scan fallback (non-pushable filter) | `22,618 µs` | `323×` slower |

Peak RSS for the full two-database 10,000-row benchmark process: `27.7 MiB`.

### Live HTTP Throughput (`wrk -t4 -c64 -d5s`, `loops: 4`)

| Endpoint | Requests / sec | Avg Latency | Peak RSS (`VmHWM`) |
| --- | --- | --- | --- |
| `GET /messages/1` | `169,909 req/s` | `367 µs` | `76.3 MiB` (combined run) |
| `POST /messages` (schema-validated + default) | `85,557 req/s` | `1.34 ms` | `76.3 MiB` (436k records in memory) |

## Design Divergences

See [DIVERGENCES.md](DIVERGENCES.md) for intentional improvements and differences from the original Crystal Alumna implementation.
