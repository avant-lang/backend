# Alumna for Avant Changelog

## 0.2.0 - 2026-12-19

### Added

* Single-import public facade (`alumna.av`) using `pub import` re-exports backed by focused internal modules under `alumna/`.
* Trailing-lambda DSL for service configuration (`app.memory("/messages", schema: sc) (s) { ... }`), non-CRUD action endpoints (`app.action("/health", on: :find) (ctx) { ... }`), and single-method service overrides (`Service.with_find`/`with_get`/`with_create`/`with_update`/`with_patch`/`with_remove`).
* Full `App.listen(...)` production lifecycle with `SIGINT`/`SIGTERM` graceful drain, optional `0600` Unix domain socket (`provider: :local`), periodic `app.every(Duration)` jobs, and idempotent LIFO `on_stop` hooks.
* Persistent WAL `SqliteService` with `PRAGMA synchronous=NORMAL`, cached prepared statements, SQLite expression/unique/compound/partial indexes, indexed SQL uniqueness checks, and SQL `WHERE`/`ORDER BY`/`LIMIT`/`OFFSET` pushdown with `MemoryService` parity.
* `BuildError` centralized configuration validation at `app.compile()`, `Result` ADT (`one`/`many`/`none`), `Provider` enum, `std.time.Duration` across all timeouts/TTLs/windows, `pub get` read-only `Context` metadata, and typed internal context fields (`session_id`, `req_t0`, `cache_hit`, `cache_fgen`).
* `DIVERGENCES.md` and `tools/check-examples.sh` (verifying formatting, all examples, README Quick Start, and the full test suite).

### Performance

* **In-Memory CRUD (`wrk -t4 -c64`, 4 threads):** zero-allocation `HeadersView.from_http`, lazy `HttpOverrides`, direct Hash iteration in `msgpack`, atomic `apply_patch_record`, single-encode `create`/`update`, and optimistic versioned CAS `MemoryService.patch` lifted throughput to `117,149 req/s` CREATE (+28%), `166,646 req/s` READ (+7%), `110,496 req/s` UPDATE (+24%), and `168,131 req/s` DELETE at `62.3 MiB` peak RSS.
* **SQLite CRUD (`wrk -t4 -c64`, 4 threads):** cached prepared statements, `PRAGMA synchronous=NORMAL`, and single-encode JSON ID splicing lifted throughput to `24,938 req/s` CREATE (+58%), `105,144 req/s` READ (+111%), `39,243 req/s` UPDATE (+75%), and `42,006 req/s` DELETE (+33%) at `12.7 MiB` peak RSS.
* **SQLite 10,000-row filtered+sorted+paginated `find`:** `70 µs/query` with expression indexes + SQL pushdown vs. `22,618 µs/query` full-scan fallback (`323×` faster).

### Fixed

* Hardened MessagePack non-finite float encoding, `HeadersView` case-insensitivity, root-mounted `/:id` routing, 204/302 empty `Content-Type`, `X-Forwarded-For` 2048-byte cap and no-fallthrough to `X-Real-IP`, strict `$sort` parsing, `Schema` ISO-8601/Bytes coercion and UTF-8 character length checks, `$unset` with `required_on`, `Session.rotate` failure safety, route-before-body-decode, WS frame validation, and SQLite `$ne`/`$nin` NULL three-valued logic.
