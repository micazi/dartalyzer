# Changelog

## 1.1.0

<!-- dartalyzer-release-commits:1.1.0 -->
- feat: add query references command and mcp reference tool
<!-- /dartalyzer-release-commits -->


- **Full Symbol Reference Tracking:** Expanded AST relationship extraction and `SqliteIndex` queries to track property/getter reads and writes, constructor invocations (including `const`, named, redirecting, and tear-offs), annotations, pattern destructuring/assignments, and accurate call-site coordinates.
- **References Query (CLI & MCP):** Added `dartalyzer query references` and the `dartalyzer_get_references` MCP tool with `--kind` filtering across calls, reads, writes, instantiations, annotations, and type references.
- **Dart SDK Compatibility:** Lowered the minimum Dart SDK constraint to `^3.12.0` (`analyzer: ^14.0.0`) for compatibility with Flutter's pinned Dart `3.12.2` and `3.13+`.

## 1.0.0

Initial production release of Dartalyzer under the MIT License.

- **Three Deterministic Core Engines + Reactive Coordinator:** Project topology modeling (`DartalyzerProject`), semantic AST analysis (`DartalyzerAnalysisEngine`), persistent SQLite3 + FTS5 index (`DartalyzerIndexEngine`), and authoritative SHA-256 reconciliation with debounced filesystem watching (`DartalyzerCoordinator`).
- **Standalone CLI (`dartalyzer`):** `init`, `index`, `watch`, `docs`, `query` (`search`, `symbol`, `file`, `callers`, `callees`, `hierarchy`, `diagnostics`), `status`, `clean`, and `mcp`, with `--json` output and POSIX exit codes.
- **Model Context Protocol Server (`dartalyzer mcp`):** `stdio` JSON-RPC 2.0 server (`2025-03-26` and `2024-11-05`) exposing 8 deterministic code-intelligence tools and 3 context/health resources.
- **Production Hardening:** Cross-process `writer.lock` serialization, zero-egress core verification, 100k+ LOC `< 500 ms` incremental reconciliation benchmarks, `DartSdkLocator` AOT resolution, and macOS (`arm64` + `x64`) native CLI + `libsqlite3` bundling.
