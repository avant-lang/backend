# Design Divergences from Crystal Alumna

This document records deliberate architectural improvements and semantic differences between `avant-alumna` and the original Crystal Alumna backend (`backend/`).

## Concurrency & Frozen Runtime (`const class`)

- `CompiledApp`, `Service`, `Schema`, `Rule`, `Cache`, `SessionStore`, `RateLimitStore`, and `Mailer` are Avant `const class` values. Because Avant enforces compile-time immutability and thread-safety across `spawn` boundaries, a `CompiledApp` is shared directly across multi-threaded HTTP event loops (`loops: N`) without locks on routing or rule dispatch.
- Mutable adapter state (`MemoryService`, `SqliteService`, `MemoryCache`, `Connections`, `MemoryMailer`) lives inside `sync.Mutex(...)` with compile-time isolation checks preventing reference leaks outside the lock.
- Server concurrency is configured via `loops: N` (multi-threaded event loops inside a single process) rather than forked OS worker processes (`workers: N`).

## Naming & Surface Simplification

- Port interfaces drop the `Port` suffix (`Service`, `Cache`, `SessionStore`, `RateLimitStore`, `Mailer`, `Connections`, `SerializerKind`) for cleaner signatures while remaining interchangeable via closure-backed adapters.
- Builder methods on `App` and service configuration blocks drop the `use_` prefix (`app.memory`, `app.sqlite`, `app.mount`, `app.action`, `app.cors`, `app.logger`, `app.rate_limit`, `app.jwt`, `app.session`, `s.cache`).
- `SchemaBuilder` and `AppBuilder` are not exposed as separate user-facing types; `Schema.new()...` and `App.new()...` are directly fluent, and service configuration uses Avant trailing lambdas (`app.memory("/messages", schema: sc) (s) { ... }`).
- `Method`, `Phase`, `Scope`, `Provider`, `Op`, `FieldType`, and `Result` use algebraic types and enums (`Result.one(rec)`, `Result.many(rows)`, `Result.none`) instead of stringly-typed flags or nullable triple fields.
- Request metadata on `Context` (`method`, `path`, `id`, `provider`, `params`, `headers`, `http`) uses `pub get` read-only public fields so rules can read them freely without accidentally corrupting routing metadata.
- Internal rule state (`session_id`, `req_t0`, `cache_hit`, `cache_fgen`) uses typed fields on `Context` rather than magic keys inside `ctx.store`, keeping `ctx.store` strictly for user/application `Record` data.

## Validation, Queries & Security Hardening

- Mounting a service with `schema:` automatically appends validation on `:create`, `:update`, and `:patch` after user `before` rules.
- Custom string formats are passed per-field via `CustomFormat.new(name, check, message)` rather than mutating a global format registry, preserving thread safety and test isolation.
- When `$limit` is omitted from a query and `default_query_limit` is unset, `max_query_limit` is applied as a safe upper bound so unpaginated requests cannot accidentally dump unbounded tables.
- Invalid configuration (duplicate mount paths, wildcard CORS with credentials, empty JWT secret, negative limits, invalid proxy CIDRs) is collected and returned as a typed `BuildError` from `app.compile()` rather than panicking mid-setup.
- Route and HTTP method resolution run before request body decoding so unknown routes (`404`) and disallowed methods (`405`) never spend CPU decoding untrusted payloads.
- In-memory stores (`MemoryCache`, `MemorySessionStore`, `MemoryRateLimitStore`) enforce bounded capacity with eviction (preserving non-TTL cache generation keys), and `Mail.build` rejects CR/LF header injection and blank `reply_to` addresses.
- Both `MemoryService` and `SqliteService` support `$unset` on `patch`, immutable `id`, canonical integer IDs (`"01"` returns `404`), single and compound unique constraints, and `404`-before-`422` semantics on `update`/`patch`.
- `App.listen` runs `on_stop` hooks in reverse (LIFO) order with idempotent execution so dependent resources tear down cleanly.
