# Dartalyzer

**Local-first, deterministic code-intelligence and MCP engine for Dart and Flutter projects.**

Dartalyzer models project topology, runs semantic AST analysis via `package:analyzer`, compiles a persistent SQLite3 + FTS5 index (`.dart_tool/dartalyzer/index.db`), and exposes deterministic queries through a standalone CLI, a **Model Context Protocol (`mcp`) `stdio` server**, and a clean Dart library API.

- **100% Local-First & Zero Network Egress:** Deterministic core workflows run entirely offline on local files.
- **Persistent SQLite3 + FTS5 Index:** Incremental content-hashed reconciliation, CamelCase-aware BM25 lexical search, symbol lookups, type hierarchies, call graphs, and compiler diagnostics.
- **Reactive Filesystem Watcher:** Debounced incremental updates with AST signature diffing and pre-commit hash verification.
- **AI-Agent Ready (`dartalyzer mcp`):** Exposes 8 deterministic MCP tools and 3 context/health resources over `stdio` JSON-RPC 2.0 (`2025-03-26` & `2024-11-05`).

---

## Installation

### Homebrew (macOS — Apple Silicon & Intel)

```bash
brew install micazi/tap/dartalyzer
```

### pub.dev (macOS, Linux, Windows)

```bash
dart pub global activate dartalyzer
```

### GitHub Releases (macOS Precompiled Archives)

Download `dartalyzer-1.0.0-macos-arm64.tar.gz` or `dartalyzer-1.0.0-macos-x64.tar.gz` (plus `SHA256SUMS.txt`) from [GitHub Releases](https://github.com/micazi/dartalyzer/releases).

### Dart Library Dependency

```bash
dart pub add dartalyzer
```

---

## Quick Start

### CLI

```bash
# 1. Initialize .dartalyzer/config.json in a Dart or Flutter project
dartalyzer init -p /path/to/your_project

# 2. Build or incrementally reconcile the SQLite index
dartalyzer index -p /path/to/your_project

# 3. Query symbols, callers, references, hierarchies, and diagnostics
dartalyzer query search -q AuthService -p /path/to/your_project
dartalyzer query callers -t login -p /path/to/your_project
dartalyzer query references -t Host.spaceV2MaxS -p /path/to/your_project
dartalyzer query hierarchy -s BaseRepository -p /path/to/your_project
dartalyzer status -p /path/to/your_project
```

### MCP Server (`stdio`)

Configure your AI coding client (Claude Desktop, Cursor, Windsurf, etc.):

```json
{
  "mcpServers": {
    "dartalyzer": {
      "command": "dartalyzer",
      "args": ["mcp", "-p", "/path/to/your_project"]
    }
  }
}
```

### Dart API

```dart
import 'package:dartalyzer/dartalyzer.dart';

Future<void> main() async {
  final coordinator = await DartalyzerCoordinator.open('.');
  try {
    final index = await coordinator.buildIndex();
    final hits = await index.searchLexical('AuthService');
    for (final hit in hits) {
      print('${hit.symbol.name} (${hit.symbol.kind.label})');
    }
  } finally {
    await coordinator.close();
  }
}
```

---

## Why don't I just use the official Dart MCP server?

They solve different problems and **work best together**:

- **Official `dart mcp-server`** excels at **live app runtime & SDK workflows** — Flutter `widget_inspector`, `hot_reload` / `hot_restart`, `get_runtime_errors`, `run_tests`, `pub`, and `lsp` cursor `hover`.
- **`dartalyzer mcp`** is a **persistent, low-token architectural & static code-intelligence engine** — giving agents instant cross-session symbol search, call graphs (`callers` / `callees`), type hierarchies, and project topology without booting a VM or flooding the context window.

### Head-to-Head Benchmark (`Dart 3.14.0`, `192` Dart files, `macos/arm64`)

| Metric | Official `dart mcp-server` | `dartalyzer mcp` (`1.0.0` native) | Result |
| --- | --- | --- | --- |
| **Cold startup (`initialize`)** | `1,250.7 ms` | **`51.3 ms`** | **~24x faster** |
| **Tool schema prompt overhead** | ~`4,968` tokens (14 tools) | **~`1,085` tokens** (8 tools) | **~78% fewer schema tokens** |
| **Symbol lookup (`DartalyzerCoordinator`)** | `2,616.4 ms` (`lsp`) | **`20.2 ms`** (`get_symbol` / FTS5) | **~129x faster** |
| **Callers / Callees / Type hierarchy / Topology** | Not available | **`18.6`–`21.0 ms`** | Graph queries built in |
| **Peak process-tree RSS (after analysis)** | `894.8 MB` | **`538.8 MB`** | **~40% lower RAM** |

> See **[doc/BENCHMARKS.md](doc/BENCHMARKS.md)** for full methodology, capability matrix, **97.5% LLM token reduction**, and **100k+ LOC (`54.6 ms` median reconcile)** benchmarks.

---

## Documentation & Contributing

- **[doc/USAGE.md](doc/USAGE.md):** Complete CLI flags, JSON output schemas, MCP tools/resources, configuration, and Dart API reference.
- **[doc/BENCHMARKS.md](doc/BENCHMARKS.md):** Full MCP comparison, token-efficiency, and 100k+ LOC scale & watch memory benchmarks.
- **[doc/CONTRIBUTING.md](doc/CONTRIBUTING.md):** Development workflow, local Git hooks, testing, and commit conventions.
- **[CHANGELOG.md](CHANGELOG.md):** Release history.

## License

MIT License — see [LICENSE](LICENSE). Copyright (c) 2026 Michael Aziz ([Micazi](https://micazi.dev)).
