# Alumna

A minimalist, service-oriented backend framework for [Avant](https://github.com/avant-lang/avant), designed around three ideas: simplicity, explicitness, and performance. It compiles ahead of time to a single native binary with zero external dependencies, giving you HTTP REST and WebSocket JSON-RPC APIs backed by schemas, flat rule pipelines, and pluggable storage adapters.

## Backend can be simple

```avant
import app { App, ServiceBuilder }
import rule.builtin
import schema.schema { Schema }
import service.context { RuleContext }
import service.error { ServiceError }
import std.http

fn main {
  message_schema = Schema.builder()
    .str("body", min_length: 1, max_length: 500)
    .str("author", min_length: 1)
    .bool("read", required: false)
    .build()

  authenticate = (ctx: RuleContext): ServiceError? {
    if ctx.headers.get("authorization") == "Bearer my-secret" {
      return nil
    }
    ServiceError.unauthorized()
  }

  my_app = App.builder()
    .use_memory("/messages", schema: message_schema, setup: (sb: ServiceBuilder) {
      sb.before(authenticate)
      sb.before(builtin.validate(message_schema), on: :write)
    })
    .build()

  if srv = http.listen(3000, host: "127.0.0.1") {
    _ = my_app.mount_server(srv)
    puts("Listening on http://127.0.0.1:3000/messages")
    srv.serve()
  } else e {
    puts("listen failed: ${e.message}")
  }
}
```

---

## Table of Contents

- [Philosophy](#philosophy)
- [Status](#status)
- [Requirements and Installation](#requirements-and-installation)
- [Core Architecture](#core-architecture)
- [1. Services](#1-services)
  - [HTTP Routing Mapping](#http-routing-mapping)
  - [Querying](#querying)
  - [Query Limit Caps](#query-limit-caps)
  - [Built-in Adapters](#built-in-adapters)
  - [Writing a Custom Adapter](#writing-a-custom-adapter)
  - [Inter-Service Communication](#inter-service-communication)
- [2. Schemas](#2-schemas)
  - [Nested Fields (Objects and Arrays)](#nested-fields-objects-and-arrays)
  - [Default Values and Nullability](#default-values-and-nullability)
  - [Indexes and Unique Constraints](#indexes-and-unique-constraints)
  - [Conditional Requirements](#conditional-requirements)
  - [Strict Validation, `$unset`, and Read-Only Fields](#strict-validation-unset-and-read-only-fields)
  - [Formats](#formats)
- [3. Rules](#3-rules)
  - [Defining Rules](#defining-rules)
  - [Execution Order and Phases](#execution-order-and-phases)
  - [After Commit](#after-commit)
  - [Targeting Methods with `on:`](#targeting-methods-with-on)
  - [The Rule Context](#the-rule-context)
  - [Headers and Params Views](#headers-and-params-views)
  - [Sharing State with `ctx.store`](#sharing-state-with-ctxstore)
- [4. Built-in Rules](#4-built-in-rules)
  - [Validation](#validation)
  - [Timestamp](#timestamp)
  - [CORS](#cors)
  - [Logger](#logger)
  - [Rate Limiter](#rate-limiter)
  - [Cache](#cache)
  - [Session](#session)
  - [JWT](#jwt)
- [5. Server Setup, Real-Time, and Background Jobs](#5-server-setup-real-time-and-background-jobs)
  - [Mounting on `std.http.Server`](#mounting-on-stdhttpserver)
  - [WebSockets](#websockets)
  - [Connections and Topics](#connections-and-topics)
  - [Periodic Jobs and Stop Hooks](#periodic-jobs-and-stop-hooks)
  - [Trusted Proxies](#trusted-proxies)
- [6. Mail](#6-mail)
  - [Message](#message)
  - [Send](#send)
  - [Send After a Write](#send-after-a-write)
  - [MemoryMailer](#memorymailer)
- [Developer Experience](#developer-experience)
- [Serialization](#serialization)
- [Full Example](#full-example)
- [Testing](#testing)
  - [Testing Rules](#testing-rules)
  - [Testing Applications](#testing-applications)
  - [Testing WebSockets](#testing-websockets)
  - [Testing Adapters](#testing-adapters)
  - [Running the Test Suite](#running-the-test-suite)
- [Performance](#performance)
- [Roadmap](#roadmap)
- [Design Decisions and Trade-offs](#design-decisions-and-trade-offs)
- [Contributing](#contributing)
- [License](#license)

---

## Philosophy

Most backend frameworks ask you to learn their full architecture before you can write a single working endpoint. Alumna takes the opposite approach.

The entire model fits in your head at once. There is no magic, no dependency injection container, no decorator metadata, and no implicit resolver chain. Every moving piece is visible and explicit, so a developer new to a codebase can read a service definition and understand the full execution path in minutes.

Alumna inherits Avant's runtime model: ahead-of-time LLVM compilation, a single self-contained native binary, zero external runtime dependencies, value-struct errors instead of exceptions, and `const class` immutability for safe multi-threaded execution.

---

## Status

Alumna for Avant is in early development (`v0.1.0`). The core is implemented and tested: HTTP REST, WebSocket JSON-RPC, the four-phase rule pipeline (`before`, `after`, `after_commit`, `on_error`), strict schemas, typed query filtering, JSON and MessagePack codecs, trusted proxy handling, periodic jobs, the mail port, and the in-process testing toolkit.

Included in this repository with zero external dependencies:

- **Storage adapters:** `MemoryAdapter` (in-memory, thread-safe) and `SqliteAdapter` (backed by Avant's vendored `std.sqlite`).
- **Built-in rules and stores:** `validate`, `timestamp`, `cors`, `logger`, `rate_limit` (`MemoryRateLimitStore`), `cache` (`MemoryCache`), `Session` (`MemorySessionStore`), and `jwt_rule` (HS256).
- **Real-time and mail ports:** `MemoryConnections` for single-process WebSocket fan-out, and `MemoryMailer` for in-process mail recording.

Not yet shipped in this version: separate external adapter/store/mailer packages (MongoDB, PostgreSQL, MySQL, Redis, NATS, SES, SMTP), a built-in `App.listen` / graceful shutdown wrapper, Unix domain socket listeners, and custom serializer plugins. See [Roadmap](#roadmap).

---

## Requirements and Installation

- **Avant** `>= 0.60.0`
- No external system libraries and no `[link]` entry are required.

Add `alumna` to your project's `avant.toml`:

```toml
[dependencies]
alumna = { git = "https://github.com/avant-lang/alumna.git", rev = "v0.1.0" }
```

Then fetch dependencies:

```sh
avant fetch
```

Avant resolves a fetched dependency's modules directly from its repository root with **no package prefix**:

```avant
import app { App, ServiceBuilder }
import rule.builtin
import schema.schema { Schema }
```

Avoid naming your own top-level modules `app`, `core`, `http`, `mail`, `rule`, `schema`, `service`, `store`, or `testing`, since Avant reports duplicate module paths as an explicit error.

---

## Core Architecture

Alumna is built around three decoupled concepts plus a strict build-time freeze:

1. **Services:** Adapters exposing six uniform data methods (`find`, `get`, `create`, `update`, `patch`, `remove`) plus `options` for CORS preflights, wired automatically to HTTP REST and WebSocket JSON-RPC.
2. **Schemas:** Immutable definitions of data shapes (`Schema.builder()...build()`), used for strict input validation, query type coercion, and index/uniqueness metadata.
3. **Rules:** Single-responsibility functions (`fn(RuleContext): ServiceError?`) that handle concerns such as authentication, validation, logging, rate limiting, and caching in a flat, predictable pipeline.

You configure everything through mutable builders (`SchemaBuilder`, `AppBuilder`, `ServiceBuilder`). Calling `.build()` compiles all per-method rule pipelines and produces a frozen `const class App` that is safe to share across worker threads without locks.

---

## 1. Services

A service in Alumna wraps a data adapter. Instead of writing manual controllers and routes, you mount a service at a path and Alumna maps HTTP verbs (and WebSocket JSON-RPC frames) directly to its methods.

Use `use_memory` for an in-memory service, or `use_service` with any `ServicePort`:

```avant
my_app = App.builder()
  .use_memory("/messages", schema: message_schema, setup: (sb: ServiceBuilder) {
    sb.before(authenticate)
    sb.before(builtin.validate(message_schema), on: :write)
  })
  .build()
```

Paths are normalized (leading `/`, no trailing `/` except root). Mounting two services on the same normalized path panics at build time.

### HTTP Routing Mapping

| HTTP Verb | Path | Service Method | Default Success Status |
| --- | --- | --- | --- |
| `GET` | `/users` | `find` | `200` |
| `GET` | `/users/:id` | `get` | `200` |
| `POST` | `/users` | `create` | `201` |
| `PUT` | `/users/:id` | `update` | `200` |
| `PATCH` | `/users/:id` | `patch` | `200` |
| `DELETE` | `/users/:id` | `remove` | `204` |
| `OPTIONS` | `/users` or `/users/:id` | `options` | `200` (or `204` via CORS) |

### Querying

`ctx.query()` parses URL query parameters into a `Query` object (cached by `ctx.params.version`) with `$`-prefixed comparison operators and nested dot-notation.

Because query parameters arrive as strings, `query.typed_filters(schema)` coerces values against your schema (`Int`, finite `Float64`, `Bool` `"true"`/`"false"`, and `time.Time` ISO-8601 strings; `array_t` fields coerce elements using `element_type ?? :str`; unknown or untyped fields stay `String`). Malformed values return a `400 Bad Request` `ServiceError`.

```avant
// GET /users?age[$gte]=18&status[$in]=active,pending&billing.plan=pro&$limit=10&$sort=age:-1&$select=name,email

q = ctx.query()
filters = q.typed_filters(schema) // Hash(String, Array(TypedCondition)) | ServiceError
// q.limit  => 10
// q.skip   => nil
// q.sort   => [SortKey { field: "age", dir: -1 }]
// q.select => ["name", "email"]
```

- **Supported operators (`QueryOp`):** `$eq` (default when no operator is given), `$ne`, `$gt`, `$gte`, `$lt`, `$lte`, `$in`, `$nin`. Values for `$in` and `$nin` are split on `,`.
- **Sorting:** `$sort` accepts comma-separated `field:dir` pairs where `-1` or `desc` sorts descending and anything else sorts ascending.
- **Projection:** `$select` accepts comma-separated field names. Built-in adapters always retain `id`.
- **Other `$` keys:** Unknown `$`-prefixed query parameters are ignored.

### Query Limit Caps

`AppBuilder.default_query_limit` and `AppBuilder.max_query_limit` are optional `Int?` fields (both default to `nil`).

```avant
builder = App.builder()
builder.default_query_limit = 50
builder.max_query_limit = 200
```

- When the client omits `$limit`, Alumna uses `default_query_limit` if set; if `default_query_limit` is `nil` and `max_query_limit` is set, it uses `max_query_limit`.
- When a limit is present (from the client or default) and `max_query_limit` is set, Alumna clamps it to `max_query_limit`.
- Invalid `$limit` or `$skip` values (non-integer or negative) produce a `400 Bad Request` `ServiceError`. `$limit=0` is valid and returns zero rows.

### Built-in Adapters

Both built-in adapters ship in this repository, enforce single-field `unique` constraints (`422 Unprocessable Entity`), support `$unset` during `patch`, and expose `.to_port()` for `AppBuilder.use_service`.

- **`MemoryAdapter`** (`service.adapter`): Stores records MessagePack-serialized inside a `sync.Mutex` with auto-incrementing string IDs (`"1"`, `"2"`, ...). `create_indexes()` is a no-op. Ideal for prototyping, caches, and tests.
- **`SqliteAdapter`** (`service.sqlite_adapter`): Backed by Avant's vendored `std.sqlite`. Stores each record as JSON in a single `doc TEXT NOT NULL` column with an `INTEGER PRIMARY KEY AUTOINCREMENT` `id`, enables `WAL` mode with `busy_timeout=5000`, validates table names as ASCII identifiers (`[A-Za-z_][A-Za-z0-9_]*`), and serializes writes with a `sync.Mutex` and `BEGIN IMMEDIATE`. Currently opens and closes the database handle per call, performs `find` filtering/sorting and uniqueness checks by scanning rows in Avant (no SQL index creation yet), and treats non-canonical integer IDs as `404`.

```avant
import service.sqlite_adapter { SqliteAdapter }

users_port = if sa = SqliteAdapter.create_new("app.db", "users", schema: user_schema) {
  sa.to_port()
} else e {
  panic("sqlite init failed: ${e.message()}")
}
```

### Writing a Custom Adapter

Implement the `ServiceAdapter` interface (or wrap any `const class` directly in a `ServicePort`) and pass the `ServicePort` to `use_service`. `ServicePort` is closure-erased and `const`, so your adapter must be safe to invoke concurrently.

```avant
import core.types { Record, empty_record }
import schema.schema { Schema }
import service.adapter { ServicePort }
import service.context { RuleContext }
import service.error { ServiceError }

pub const class CustomAdapter {
  pub schema_opt: Schema?

  pub fn to_port: ServicePort {
    ServicePort {
      schema: schema_opt,
      find_fn: (ctx: RuleContext): Array(Record) | ServiceError { [] },
      get_fn: (ctx: RuleContext): Record? | ServiceError { nil },
      create_fn: (ctx: RuleContext): Record | ServiceError { empty_record() },
      update_fn: (ctx: RuleContext): Record | ServiceError { empty_record() },
      patch_fn: (ctx: RuleContext): Record | ServiceError { empty_record() },
      remove_fn: (ctx: RuleContext): Void | ServiceError { },
      create_indexes_fn: (): Void | ServiceError { },
    }
  }
}
```

`ServicePort.call_method` automatically converts a `nil` return from `get_fn` into `404 Not found`, maps `remove_fn` to `ServiceResult.none()` (HTTP `204`), and returns an empty record for `options`.

### Inter-Service Communication

Use `ctx.call` to invoke another mounted service completely in-memory, bypassing the network and serialization while **still running the target service's rules and validations**.

```avant
import core.types { Record, dig_str }
import service.context { RuleContext }
import service.error { ServiceError }

verify_author = (ctx: RuleContext): ServiceError? {
  uid = dig_str(ctx.data, "user_id") ?? return ServiceError.bad_request("user_id required")
  if _ = ctx.call("/users", :get, id: uid) {
    return nil
  } else _ {
    return ServiceError.unprocessable("Referenced user does not exist")
  }
}
```

Pass the target service path and resource `id:` separately (`ctx.call` does not split `/users/123`). Optional arguments are `data`, `params`, `id`, and `extra_store`:

```avant
extras: Record = ["actor": "system"]
_ = ctx.call("/audit", :create, data: ["action": "created"], extra_store: extras)
```

When `ctx.call` runs:

1. The child context gets `provider = "internal"`, `http_method = "INTERNAL"`, and `remote_ip = "127.0.0.1"`.
2. `ctx.headers` is snapshotted, and `ctx.store` is shallow-copied to the child.
3. Keys in `extra_store` overlay the child's copy without modifying the caller's `ctx.store`.

---

## 2. Schemas

Build immutable schemas with `Schema.builder()` and finish with `.build()`.

```avant
import schema.schema { Schema }

user_schema = Schema.builder()
  .str("name", min_length: 2, max_length: 100)
  .str("email", format: :email)
  .int("age")
  .bool("admin", required: false) // required defaults to true
  .build()
```

**Supported field helpers (and `FieldType` variants):**

| Helper | `FieldType` | Notes |
| --- | --- | --- |
| `.str(name, ...)` | `:str` | Supports `min_length`, `max_length`, `format`, `custom_format` |
| `.int(name, ...)` | `:int_t` | 64-bit signed `Int` |
| `.float(name, ...)` | `:float_t` | Accepts finite `Float64` or `Int` |
| `.bool(name, ...)` | `:bool_t` | `Bool` |
| `.time(name, ...)` | `:time_t` | Accepts `time.Time` values (not ISO-8601 strings) |
| `.bytes(name, ...)` | `:bytes_t` | `Bytes` |
| `.any(name, ...)` | `:any_t` | Any `AnyData` value |
| `.hash(name, setup, ...)` | `:hash_t` | Nested `SchemaBuilder` |
| `.array_of(name, of, ...)` | `:array_t` | Homogeneous array of `FieldType` |
| `.array_schema(name, setup, ...)` | `:array_t` | Array of objects validated by a nested schema |

You can also call `.field(name, kind, ...)` directly. `min_length` and `max_length` measure byte length (`s.size`) for strings and item count (`arr.size`) for arrays.

### Nested Fields (Objects and Arrays)

```avant
import schema.schema { Schema, SchemaBuilder }

org_schema = Schema.builder()
  .str("name")
  .hash("billing", (sub: SchemaBuilder) {
    sub.str("plan", min_length: 1)
    sub.str("card_last_four", min_length: 4, max_length: 4)
  })
  .array_of("tags", :str, min_length: 1, max_length: 10)
  .array_schema("members", (sub: SchemaBuilder) {
    sub.str("email", format: :email)
    sub.str("role")
  })
  .build()
```

Validation errors report dot/bracket paths such as `billing.plan` and `members[0].email`. Note that nested `hash` and `array_schema` entries validate with `:create` semantics even when the outer request is a `:patch`.

### Default Values and Nullability

Provide `default_fn: (): AnyData { ... }` to inject a value when a key is omitted on `:create` (returned values are deep-cloned via `clone_any`). There is no separate static `default:` parameter.

```avant
import core.types { AnyData }
import schema.schema { Schema }
import std.time

account_schema = Schema.builder()
  .str("email", format: :email)
  .str("status", required: false, default_fn: (): AnyData { "active" })
  .time("created_at", read_only: true, default_fn: (): AnyData { time.now() })
  .build()
```

By default, explicit `null` values are rejected. To accept `null`, pass `nullable: true`:

```avant
profile_schema = Schema.builder()
  .str("username")
  .str("bio", required: false, nullable: true)
  .build()
```

### Indexes and Unique Constraints

Mark individual fields with `unique: true` or `indexed: true` (including inside nested `hash` definitions), or declare schema-level indexes with `.index(fields, unique: false, partial: false)`:

```avant
account_schema = Schema.builder()
  .str("email", unique: true)
  .str("tenant_id", indexed: true)
  .str("phone_pair", unique: true, required: false, partial: true)
  .index(["tenant_id", "email"], unique: true)
  .build()
```

- `partial: true` requires `unique: true`; passing `partial: true` with `unique: false` panics at build time.
- `Schema.build()` precomputes `unique_fields` and `indexed_fields` (including nested dot paths) alongside `indexes`.
- `MemoryAdapter` and `SqliteAdapter` enforce single-field `unique_fields` on write, skipping missing/`nil` values and returning `422 Unprocessable Entity` on conflict. Compound `indexes` and `indexed_fields` are stored as metadata for adapters to use; neither built-in adapter enforces compound uniqueness or creates SQL indexes yet.

### Conditional Requirements

Use `required_on` when a field is required only for specific methods:

```avant
post_schema = Schema.builder()
  .str("title", required_on: [:create, :update], min_length: 1)
  .str("body", required_on: [:create])
  .build()
```

When `required_on` is omitted, `required: true` applies to `:create` and `:update` and is waived on `:patch`.

### Strict Validation, `$unset`, and Read-Only Fields

Schemas are **strict by default** (`Schema.builder(strict: true)`). Unknown keys are rejected with `"unknown field"` (HTTP `422`), and strictness cascades to nested hashes and object arrays. Pass `Schema.builder(strict: false)` to allow unknown fields.

On root `:patch` requests, the reserved `"$unset"` key is allowed as a JSON object mapping field names to truthy/marker values. Strict validation checks each key inside `"$unset"` (rejecting `read_only` fields with `"field is read-only"`, required fields with `"cannot unset required field"`, and unknown fields under `strict: true`). Both `MemoryAdapter` and `SqliteAdapter` strip unset keys (ignoring `"id"`).

Mark server-managed fields with `read_only: true` so clients cannot send them during write operations (`"is read-only"`), while your rules and `default_fn` remain free to populate them:

```avant
item_schema = Schema.builder()
  .str("name")
  .time("created_at", read_only: true)
  .time("updated_at", read_only: true)
  .build()
```

### Formats

Built-in `FormatKind` values (zero-allocation checks in `schema.formats`):

- `:email` — email address validation
- `:url` — `http://` or `https://` URLs
- `:uuid` — 36-character `8-4-4-4-12` hex UUIDs
- `:object_id` — 24 hex characters (`0-9`, `a-f`, `A-F`)

For custom rules, pass a `CustomFormat` directly to the field (there is no global format registry):

```avant
import schema.formats { CustomFormat }
import schema.schema { Schema }

hex_color = CustomFormat {
  name: "hex_color",
  check: (v: String): Bool { v.starts_with("#") && (v.size == 4 || v.size == 7) },
  err_msg: "must be a valid hex color",
}

product_schema = Schema.builder()
  .str("color", custom_format: hex_color)
  .build()
```

---

## 3. Rules

A rule has type `Rule = fn(RuleContext): ServiceError?`. Returning `nil` continues the pipeline; returning a `ServiceError` halts it immediately and jumps to the error phase.

### Defining Rules

```avant
import service.context { RuleContext }
import service.error { ServiceError }

require_auth = (ctx: RuleContext): ServiceError? {
  if ctx.headers.get("authorization") == "Bearer my-secret" {
    return nil
  }
  ServiceError.unauthorized()
}
```

### Execution Order and Phases

Attach rules globally on `AppBuilder` or per service on `ServiceBuilder` in four phases: `before`, `after`, `after_commit`, and `on_error`.

**Pipeline order:**

1. `app.before`
2. `service.before`
3. **Service method** (`find`, `get`, etc.) — *skipped if a `before` rule sets `ctx.result`*
4. `service.after`
5. `app.after`
6. `service.after_commit` — *only if the service method actually ran*
7. `app.after_commit`

If any rule or service method returns a `ServiceError`, execution jumps immediately to:

8. `service.on_error` *(skipped if the error occurred inside `app.before`)*
9. `app.on_error`

Pipelines are compiled and frozen once inside `AppBuilder.build()` into flat per-method dispatch arrays.

### After Commit

Use `after_commit` for side effects that must not run on a cache hit or short-circuit (for example, publishing an event or sending mail after a write):

- Runs after a successful `after` phase, and **only** when `ServicePort.call_method` ran (including a successful `remove` returning HTTP `204`).
- Skipped when a `before` rule sets `ctx.result` (such as a cache hit) or when an error occurs earlier.
- Runs in `service` → `app` order for every `ctx.provider`.
- If an `after_commit` rule returns a `ServiceError`, the error pipeline runs and the client sees an error, **even though the adapter write already completed**. Alumna does not roll back writes.
- Keep `cache` and `logger` on `before` and `after` (and `on_error` for logging errors), not `after_commit`.

### Targeting Methods with `on:`

`MethodScope` accepts:

- Individual methods: `:find`, `:get`, `:create`, `:update`, `:patch`, `:remove`, `:options`
- Shorthands:
  - `:read` → `find`, `get`
  - `:write` → `create`, `update`, `patch` (excludes `remove`)
  - `:mutate` → `create`, `update`, `patch`, `remove`
  - `:all` (default) → all methods **except** `options`

`options` is excluded from `:all` so auth and validation rules do not block CORS preflights. Opt in explicitly with `on: :options`.

To target multiple scopes at once, use `before_on` on `AppBuilder`, or `before_on`, `after_on`, and `after_commit_on` on `ServiceBuilder`:

```avant
sb.before_on(my_rule, [:find, :get])
```

### The Rule Context

| Field | Type | Description |
| --- | --- | --- |
| `ctx.path` | `String` | Matched service path |
| `ctx.method` | `ServiceMethod` | Resolved method (`:find`, `:create`, etc.) |
| `ctx.http_method` | `String` | Raw HTTP verb (`"GET"`, `"POST"`, `"INTERNAL"`, etc.) |
| `ctx.remote_ip` | `String` | Resolved client IP (respects trusted proxies) |
| `ctx.provider` | `String` | Request source (`"rest"`, `"websocket"`, `"internal"`, or custom) |
| `ctx.id` | `String?` | Targeted resource ID, if any |
| `ctx.phase` | `RulePhase` | Current phase (`:before`, `:after`, `:after_commit`, `:error`) |
| `ctx.params` | `ParamsView` | Case-sensitive query parameter view with mutable overlay |
| `ctx.headers` | `HeadersView` | Case-insensitive header view with mutable overlay |
| `ctx.data` | `Record` | Parsed request body |
| `ctx.result` | `ServiceResult` | Response payload; set via `set_result`, `set_record`, or `set_records` |
| `ctx.result_set` | `Bool` | `true` once a result has been assigned (short-circuits the service method) |
| `ctx.error` | `ServiceError?` | Captured error during the `on_error` phase |
| `ctx.http` | `HttpOverrides` | Override `status`, `location` redirect, response `headers`, and `cookies` |
| `ctx.store` | `Record` | Per-request `Hash(String, AnyData)` scratchpad |

*Note:* All fields on `RuleContext` are `pub` mutable fields rather than compiler-enforced read-only getters; treat `provider` and `id` as read-only by convention.

### Headers and Params Views

`HeadersView` (case-insensitive) and `ParamsView` (case-sensitive) keep an in-memory overlay on top of the incoming request headers/parameters. Calling `set` makes changes visible to downstream rules and the service without mutating the original `http.Request`. To send a header back in the HTTP response, call `ctx.http.set_header(name, value)`.

### Sharing State with `ctx.store`

`ctx.store` is a `Record` (`Hash(String, AnyData)`) shared across phases of a request (and across frames of a WebSocket connection). Built-in rules store data here too (for example, `session` or `jwt`, `connection_id`, and `alumna.cache.hit`).

---

## 4. Built-in Rules

All eight built-in rules live in `rule.builtin` and have zero external dependencies.

### Validation

```avant
sb.before(builtin.validate(user_schema), on: :write)
// Or, inside ServiceBuilder when the adapter carries a schema:
sb.validate_schema()
```

Runs `schema.validate(ctx.data, ctx.method)` and returns `422 Unprocessable Entity` (`"Validation failed"`) with a `details` map of field paths to messages when errors exist.

### Timestamp

```avant
sb.before(builtin.timestamp(["created_at"]), on: :create)
sb.before(builtin.timestamp(["updated_at"]), on: :write)
```

Writes `time.now()` into each listed key of `ctx.data`. Place `timestamp` **after** `validate` when those fields are marked `read_only: true` or omitted from a strict schema.

### CORS

```avant
cors_rule = builtin.cors(
  origins: ["https://app.example.com"],
  credentials: true,
)

app_builder
  .before(cors_rule, on: :all)
  .before(cors_rule, on: :options)
```

- Defaults: `origins: ["*"]`, `methods: ["GET", "POST", "PUT", "PATCH", "DELETE", "OPTIONS"]`, `headers: ["Content-Type", "Authorization"]`, `credentials: false`, `max_age: 86400`.
- Combining a wildcard origin (`"*"`) with `credentials: true` panics at boot.
- Sets `Vary: Origin` for non-wildcard origins.
- On `OPTIONS` requests containing `Access-Control-Request-Method`, sets preflight headers, sets `ctx.http.status = 204`, and short-circuits with an empty record.

### Logger

```avant
log_rule = builtin.logger((line: String) { puts(line) })

app_builder
  .before(log_rule)
  .after(log_rule)
  .on_error(log_rule)
```

Records a monotonic timestamp (`now_us()`) in `ctx.store["alumna.t0"]` during `:before` and calls your `sink` callback in later phases with:

```text
127.0.0.1 "GET /users/123" 200 1.42ms
```

Control characters and quotes in the path are sanitized to spaces.

### Rate Limiter

```avant
rl_store = builtin.MemoryRateLimitStore.create_new().to_port()
app_builder.before(builtin.rate_limit(limit: 100, window_sec: 60, store: rl_store))
```

- Defaults: `limit: 100`, `window_sec: 60`, a fresh `MemoryRateLimitStore` if `store:` is omitted, and `key_fn` returning `ctx.remote_ip`. Panics if `window_sec <= 0`.
- Skips `OPTIONS`.
- Sets `X-RateLimit-Limit`, `X-RateLimit-Remaining`, and `X-RateLimit-Reset`.
- Over limit → `429 Too Many Requests`. `StoreError` → `500 Internal server error` (`"rate limit store unavailable"`).
- `MemoryRateLimitStore.create_new(cleanup_every: 1024, max_entries: 65536)` expires windows using a monotonic clock and caps total entries. Share one `store` port across rules that should share counters.

### Cache

```avant
import store.cache { MemoryCache }

cache_port = MemoryCache.create_new().to_port()
cache_rule = builtin.cache(cache_port, 30000) // ttl_ms (30 seconds)

sb.before(cache_rule, on: :read)
sb.after(cache_rule, on: :all)
```

- **`ttl_ms`** must be `> 0` (panics otherwise).
- **Get caching:** Keyed as `alumna:get:${path.size}:${path}:${id}`. On a hit, sets `ctx.store["alumna.cache.hit"] = true` and `ctx.result`, skipping the adapter (and `after_commit`). On a miss, `:after` fills the entry with `set_nx` so it does not overwrite a concurrent write. Mutations update the key on `create`/`update`/`patch` and delete it on `remove`.
- **Find caching:** Keyed as `alumna:find:${gen}:${path.size}:${path}:${fingerprint}` using a SHA-256 query fingerprint and a per-path generation counter (`alumna:fgen:${path}`, stored without a TTL). Every mutation increments the generation so stale lists expire naturally without scanning keys. On a read miss, `:after` populates the entry only if the generation is still unchanged.
- **Corrupt entries & store errors:** Corrupt JSON entries are deleted and treated as misses. Any `StoreError` returns `500` (`"cache store error"`).
- **Internal calls:** `skip_providers` defaults to `["internal"]`, so `ctx.call` reads bypass the cache while internal writes still update get keys and bump generations.
- **`MemoryCache.create_new(cleanup_every: 1024, max_entries: 65536)`** expires entries on a monotonic clock and, when full, evicts expired keys first, then TTL-bearing keys, then non-`alumna:fgen:` keys.

### Session

```avant
sess = builtin.Session.create_new(
  store: builtin.MemorySessionStore.create_new(default_ttl_sec: 86400).to_port(),
  secure: true,
)

sb.before(sess.rule())
```

Keep one `Session` instance for both `sess.rule()` and `start` / `stop` / `rotate` so cookie name and flags stay aligned.

- **Defaults:** `cookie_name: "alumna.sid"`, `store_key: "session"`, `required: true`, `skip_providers: ["internal", "local"]`, `http_only: true`, `secure: false`, `same_site: :lax`, `path: "/"`, `domain: ""`. Panics on empty `cookie_name` or `same_site: :none` with `secure: false`.
- **Lifecycle methods:** `sess.start(ctx, data, ttl_sec: nil): String | ServiceError`, `sess.stop(ctx): Void | ServiceError`, and `sess.rotate(ctx, data, ttl_sec: nil): String | ServiceError`. (Store failures are already mapped to `ServiceError`.)
- **Responses:** Missing cookie → `401` `"Missing session"`; unknown/expired → `401` `"Invalid or expired session"`; corrupt JSON → `401` `"Corrupt session"`; `StoreError` → `500` `"session store error"`. Skips `OPTIONS` and `skip_providers`.
- **`MemorySessionStore.create_new(default_ttl_sec: 86400, cleanup_every: 1024, max_entries: 65536)`** uses a fixed expiry deadline (not sliding) and caps entries.

### JWT

HS256 encoding and verification using constant-time HMAC-SHA256.

```avant
import core.types { Record }
import rule.builtin
import std.time

secret = "your-256-bit-secret"
sb.before(builtin.jwt_rule(secret))

// Issue a token (e.g., inside a login rule):
claims: Record = ["sub": "user-1", "exp": time.now().sec + 3600]
token = builtin.jwt_encode(claims, secret)
```

- **`jwt_rule` options:** `store_key: "jwt"`, `header: "Authorization"`, `scheme: "Bearer"`, `required: true`, `skip_providers: ["internal", "local"]`, `leeway: 0`, `iss: nil`, `aud: nil`. Panics on empty `secret` or negative `leeway`.
- **`jwt_verify(token, secret, leeway: 0, iss: nil, aud: nil): Record | ServiceError`** validates `alg == "HS256"` (rejects `none` and all other algorithms), HMAC-SHA256 signature, `exp`, `nbf`, `iat` (Unix seconds as `Int` or finite `Float64`), `iss`, and `aud` (`String` or `Array(String)`).
- Missing header → `401` `"Missing token"`; bad scheme → `401` `"Invalid authorization scheme"`; invalid/expired token → `401`. Skips `OPTIONS` and `skip_providers`.

---

## 5. Server Setup, Real-Time, and Background Jobs

### Mounting on `std.http.Server`

Alumna does not wrap `http.listen` or trap OS signals itself. Create a `std.http.Server`, call `my_app.mount_server(srv, provider: "rest")`, and call `srv.serve()`:

```avant
import std.http

builder = App.builder()
builder.max_body_size = 1048576 // 1 MiB default; <= 0 disables the cap
builder.default_serializer = :json
my_app = builder.build()

if srv = http.listen(3000, host: "0.0.0.0") {
  _ = my_app.mount_server(srv)
  srv.serve()
} else e {
  puts("listen failed: ${e.message}")
}
```

`std.http.Server` handles multi-core serving directly via Avant's event loops and worker pool.

### WebSockets

`mount_server` wires WebSocket upgrade callbacks on the same HTTP server. Requests run with `ctx.provider = "websocket"`, copy handshake headers (such as `Cookie` and `Authorization`) onto every frame, and persist `ctx.store` across the lifetime of the socket.

Send JSON-RPC text frames matching your mounted services:

```json
{"id":"1","method":"find","path":"/posts","params":{"$limit":10}}
{"id":"2","method":"get","path":"/posts","resource_id":"12"}
{"id":"3","method":"create","path":"/posts","data":{"title":"Hi"}}
```

- `method` must be `find`, `get`, `create`, `update`, `patch`, or `remove`. `resource_id` is rejected on `find` and `create` (`400`).
- Replies echo `id` and contain either `result` or `error` (`message`, `status`, and optional `details`).
- Binary frames return `{"error":{"message":"Binary frames are not supported","status":400}}`.
- Frames exceeding `app.max_body_size` return status `413`.

### Connections and Topics

`app.connections` is a thread-safe `MemoryConnections` registry. Each WebSocket connection is assigned a UUIDv4 stored in `ctx.store["connection_id"]`.

- `send(id, payload): Bool` — push text to one connection.
- `watch(id, topic)` / `unwatch(id, topic)` — subscribe/unsubscribe a connection to a local topic.
- `send_topic(topic, payload): Int` — broadcast to all watchers of a topic (I/O runs outside the mutex after snapshotting recipients).
- `count(): Int` and `close_all()`.

Delivery is single-process only; combine with an external message broker (such as [nats](https://github.com/avant-lang/nats)) for cross-process fan-out.

### Periodic Jobs and Stop Hooks

Register repeated tasks with `AppBuilder.every(interval_ms, job)` (panics if `interval_ms <= 0`) and launch them with `app.start_jobs`:

```avant
import std.sync

my_app = App.builder()
  .every(15000, () {
    puts("sweeping...")
  })
  .build()

stop_ch = sync.Channel(Bool).new(1)
stop_flag = sync.AtomicBool.new(false)
done_ch = my_app.start_jobs(stop_ch, stop_flag)
```

Each job sleeps first using `stop_ch.recv(interval_ms)`, then runs the callback, and repeats until stopped (sending `1` to `done_ch` when it exits).

*Note on `on_stop`:* `AppBuilder.on_stop(hook)` appends to `builder.stop_hooks`, which `AppBuilder.build()` does **not** currently copy onto `App`. Keep a reference to the builder (or `builder.stop_hooks`) if you need to invoke registered hooks on shutdown.

### Trusted Proxies

Configure `AppBuilder.trust_proxies(mode, cidrs)` when running behind a reverse proxy or load balancer (panics on invalid CIDR):

- `:none` (default) — never trust forwarding headers; use the direct peer IP (or `"-"` if empty).
- `:all` — trust forwarding headers from any peer and return the first valid hop (useful in local development).
- `:list` — pass IPv4/IPv6 CIDR strings (for example, `["10.0.0.0/8", "fd00::/8"]`); Alumna walks the header chain right-to-left while each hop matches a trusted CIDR.

Header precedence: `Forwarded` (RFC 7239; tail-truncated to 2048 bytes, and when present does not fall through) → `X-Forwarded-For` → `X-Real-IP`.

---

## 6. Mail

Mail is a port consisting of `Mail`, `MailerPort`, `MemoryMailer`, and `MailError` in `mail.mail`. There is no built-in mail rule.

### Message

Construct validated messages with `Mail.build`:

```avant
import mail.mail { Mail }

msg = Mail.build(
  from: "noreply@example.com",
  to: ["a@example.com", "b@example.com"],
  subject: "Welcome",
  text: "Hello",
  html: "<p>Hello</p>",
  reply_to: "reply@example.com",
)
```

- `from`, `to` (`Array(String)`), `subject`, and `text` are required; `html` and `reply_to` are optional (`String?`).
- Empty or whitespace-only `from`, empty `to`, empty/whitespace recipients, and empty/whitespace `subject` return `MailError`.
- CR or LF bytes in `from`, `to`, `subject`, or `reply_to` are rejected to prevent header injection (`text` and `html` may contain line breaks).
- The `to` array is copied so later caller mutations cannot alter the `Mail`.

### Send

```avant
mailer.send(msg) // Void | MailError
```

Map `MailError` to `ServiceError` inside a rule if a failed send should fail the request:

```avant
if _ = mailer.send(msg) {
  nil
} else e {
  ServiceError.internal(e.message())
}
```

### Send After a Write

Call `mailer.send` inside `after_commit` with `on: :mutate` so messages are sent only when the service method actually executes and succeeds. Remember that returning a `ServiceError` from `after_commit` does not roll back the completed write.

### MemoryMailer

`MemoryMailer.create_new()` stores sent messages in memory and never returns `MailError`. Use `count()`, `get_at(idx)`, `clear()`, and `to_port()` in tests.

---

## Developer Experience

- **Core type aliases (`core.types`):** `AnyData` (`Nil | Bool | Int | Float64 | String | time.Time | Bytes | Array(AnyData) | Hash(String, AnyData)`) and `Record` (`Hash(String, AnyData)`), plus `empty_record()`.
- **`ServiceError` constructors (`service.error`):** `bad_request` (`400`), `unauthorized` (`401`), `forbidden` (`403`), `not_found` (`404`), `unprocessable` (`422`), `too_many_requests` (`429`), and `internal` (`500`). `bad_request` and `unprocessable` accept an optional `details: Record?`.
- **Safe deep fetching (`core.types`):** `dig(rec, "a.b.c")` and typed helpers `dig_str`, `dig_int`, `dig_float` (widens `Int` to `Float64`), `dig_bool`, `dig_time`, `dig_bytes`, `dig_record`, and `dig_array`.
- **Deep cloning (`core.types`):** `clone_any` and `clone_record`.

---

## Serialization

Alumna supports **JSON** (`application/json`, default) and **MessagePack** (`application/msgpack`) out of the box, negotiated per request from `Content-Type` and `Accept` (including `q=` weights in `0.0 < q <= 1.0`).

- **JSON (`core.json_codec`):** Uses `std.json` (yyjson) for decoding and `Buf` streaming for encoding. Encodes `time.Time` as ISO-8601 strings and `Bytes` as arrays of integers; rejects non-finite `Float64` values with `CodecError`. Decoding does not automatically convert ISO strings back to `time.Time` or integer arrays back to `Bytes`.
- **MessagePack (`core.msgpack`):** Backed by `std.msgpack`. Encodes `time.Time` as ISO-8601 strings and `Bytes` as MessagePack binary. Decoding enforces safety guards: `max_container_items = 65536`, `max_depth = 64`, string-only map keys, non-finite float rejection, trailing-byte rejection, and UTF-8 validation.

There is currently no custom serializer interface beyond `:json` and `:msgpack`.

---

## Full Example

Complete runnable examples live in `examples/`:

- `examples/messages.av` — Validation, timestamps, CORS, and live HTTP + WebSocket server.
- `examples/user_posts.av` — Multi-service app with `SqliteAdapter` persistence and inter-service `ctx.call`.
- `examples/jwt.av` — HS256 JWT authentication, rate limiting, and response caching.
- `examples/session.av` — Cookie-based sessions with `same_site: :lax` and `http_only: true`.

---

## Testing

The in-process toolkit in `testing.toolkit` executes directly against your router, compiled pipelines, and adapters without opening network sockets.

### Testing Rules

```avant
import service.context { HeadersView }
import testing.toolkit { build_ctx, run_rule }

ctx = build_ctx(headers: HeadersView.new(["authorization": "wrong"]))
res = run_rule(authenticate, ctx)
// res.error?.status == 401
```

### Testing Applications

```avant
import testing.toolkit { AppClient }

client = AppClient.new(my_app)
client.set_header("Authorization", "Bearer my-secret")
res = client.post("/users", ["name": "Alice"])
// res.status() == 201
// rec = res.json_record()
```

`AppClient` provides `get`, `post`, `put`, `patch`, `delete`, and `request`, plus `default_headers` and `peer` (default `"127.0.0.1"`).

### Testing WebSockets

```avant
import testing.toolkit { SocketClient }

ws = SocketClient.open(my_app)
reply = ws.call(:create, "/posts", data: ["title": "Hi"])
ws.close()
```

`SocketClient` exposes `send_raw`, `call` (taking `method`, `path`, `id`, `resource_id`, `data`), `pushed_count()`, and `close()`. For query parameters over WebSocket in tests, pass a raw JSON frame to `send_raw`.

### Testing Adapters

`run_adapter_suite(t, name, factory)` verifies CRUD, single-field unique `422` errors, `find` (`$gte`, `$sort`, `$limit`, `$select`), `update`, `patch` with `$unset`, `remove` + `404`, and 20 concurrent creates against any `ServicePort`:

```avant
import schema.schema { Schema }
import service.adapter { ServicePort }
import testing.toolkit { run_adapter_suite }

run_adapter_suite(t, "MyAdapter", (schema: Schema): ServicePort {
  MyAdapter.create_new(schema: schema).to_port()
})
```

### Running the Test Suite

```sh
avant test
avant test --coverage
```

---

## Performance

Measured with `avant compile --release` (Avant `v0.60.0`) using `wrk -t4 -c64 -d5s` against a `/messages` service backed by `MemoryAdapter` with schema validation on write (10 pre-seeded records):

| Metric | Value |
| --- | --- |
| Release binary size | 1.4 MB (zero external deps) |
| Release compile time | 4.63 s |
| Cold RSS | 4.2 MB |
| `GET /messages` throughput | 93,779 req/s (669 µs avg, 11.9 MB RSS) |
| `POST /messages` throughput | 41,333 req/s (2.24 ms avg, 49.4 MB peak RSS after 207k inserts) |

---

## Roadmap

- Server lifecycle ergonomics (`listen`, graceful shutdown with signal handling, Unix domain sockets, and carrying `on_stop` hooks onto `App`).
- `SqliteAdapter` indexing, SQL/JSON query pushdown, and connection reuse instead of per-call open/close.
- Official ecosystem adapters and ports built on Avant's drivers ([mongo](https://github.com/avant-lang/mongo), [redis](https://github.com/avant-lang/redis), [nats](https://github.com/avant-lang/nats)), plus PostgreSQL, MySQL, SES, and SMTP.
- Full compound-index enforcement and custom serializer support.

---

## Design Decisions and Trade-offs

- **Rules instead of middleware:** Middleware often hides ordering and intent behind a generic callback stack. A rule declares its phase (`before`, `after`, `after_commit`, `on_error`) and target methods at the registration site and returns `ServiceError?`.
- **Explicit `after` rules instead of implicit resolvers:** Rather than introducing a separate resolver layer that silently reshapes payloads based on context, Alumna transforms `ctx.result` explicitly in `after` rules so data flow stays obvious when debugging.
- **`AnyData` and `Record` instead of a JSON wrapper:** Working directly with Avant's native recursive union keeps context, rules, services, and serializers format-agnostic, letting MessagePack encode directly without unwrapping JSON objects.
- **Value-struct errors instead of exceptions:** `ServiceError`, `StoreError`, `MailError`, and `CodecError` are plain `struct` values returned in unions (`T | E`), matching Avant's no-exception design. Expected API errors (`400`, `401`, `404`, `422`, `429`) never unwind or allocate stack traces, and cannot be silently dropped.
- **Mutable builders, frozen `const class` runtime:** `Schema`, `App`, `ServicePort`, `CachePort`, and `Session` are immutable `const class` values after construction, eliminating runtime registration races and allowing lock-free sharing across worker threads.
- **Flat routing:** Alumna enforces flat `/resource` and `/resource/:id` routing for O(1) dispatch and predictable caching. Model relationships with query parameters (such as `/posts?user_id=123`).
- **Why Avant:** Concise, strongly typed, curly-brace syntax with type inference, no borrow checker, ahead-of-time LLVM compilation to a single binary, and native multi-threaded performance.

---

## Contributing

Contributions are welcome. Please open an issue before starting significant work so we can align on direction.

```sh
git clone https://github.com/avant-lang/alumna
cd alumna
avant test
```

---

## License

MIT — see [LICENSE](LICENSE).
