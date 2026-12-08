# Dartalyzer Usage Guide

Dartalyzer is a local-first, deterministic code-intelligence and context engine for Dart and Flutter projects. It models project topology, performs semantic AST analysis, compiles a persistent SQLite + FTS5 index (`.dart_tool/dartalyzer/index.db`), and exposes deterministic queries over both a CLI and a Model Context Protocol (MCP) `stdio` server.

---

## 1. Prerequisites & Running Dartalyzer

- **Dart SDK:** `^3.12.0` (`pubspec.yaml`)
- **Version:** `1.0.0`

You can install or invoke Dartalyzer in any of four ways:

### Option A — Homebrew (macOS)

```bash
brew install micazi/tap/dartalyzer
dartalyzer <command> [arguments] [flags]
```

### Option B — Activate globally from `pub.dev`

```bash
dart pub global activate dartalyzer
dartalyzer <command> [arguments] [flags]
```

### Option C — Build a native CLI bundle from source (`dart build cli`)

```bash
./tool/build_cli.sh
./build/cli/bundle/bin/dartalyzer <command> [arguments] [flags]
```

### Option D — Run directly from source

```bash
dart run bin/dartalyzer.dart <command> [arguments] [flags]
```

> [!TIP]
> Precompiled native bundles (`brew install micazi/tap/dartalyzer`, GitHub Releases, or `./tool/build_cli.sh`) include bundled `libsqlite3` with FTS5 and avoid Dart JIT startup overhead, making repeated CLI queries and `dartalyzer mcp` startup near-instant.

---

## 2. Quick Start

```bash
# 1. Initialize configuration (.dartalyzer/config.json) in a Dart/Flutter project
dartalyzer init -p /path/to/your_project

# 2. Build (or incrementally reconcile) the SQLite index (.dart_tool/dartalyzer/index.db)
dartalyzer index -p /path/to/your_project

# 3. Inspect project and index health
dartalyzer status -p /path/to/your_project

# 4. Query indexed code intelligence
dartalyzer query search -q AuthService -p /path/to/your_project
dartalyzer query callers -t login -p /path/to/your_project
dartalyzer query hierarchy -s BaseRepository -p /path/to/your_project

# 5. Start the MCP server for AI coding agents (stdio JSON-RPC 2.0)
dartalyzer mcp -p /path/to/your_project
```

---

## 3. Global Flags & Common Options

### Global Flags

| Flag | Abbreviation | Description |
| ---- | ------------ | ----------- |
| `--help` | `-h` | Show the entry banner or command-specific help. |
| `--version` | `-v` | Print installed package name and version (`dartalyzer version 1.0.0`). |

### Common Command Options

| Option | Abbreviation | Default | Applies to | Description |
| ------ | ------------ | ------- | ---------- | ----------- |
| `--path <dir>` | `-p <dir>` | `.` | All commands & `query` subcommands | Target Dart or Flutter project root directory (canonicalized). |
| `--json` | `-j` | `false` | All CLI commands except `mcp` | Emit strictly valid machine-readable JSON to `stdout`. |
| `--verbose` | `-ver` | `false` | All commands & `query` subcommands | Enable verbose `package:logging` output (`Level.ALL`), written exclusively to `stderr`. |

> [!NOTE]
> Without `--verbose`, logging defaults to `Level.WARNING` and writes only to `stderr`.

---

## 4. CLI Command Reference

Usage syntax:

```bash
dartalyzer <command> [arguments] [flags]
```

### `init`

Initializes `.dartalyzer/config.json` and directory structure for a project.

```bash
dartalyzer init [-p <dir>] [--overwrite|-o] [-j] [-ver] [-h]
```

| Option | Abbreviation | Type | Default | Description |
| ------ | ------------ | ---- | ------- | ----------- |
| `--path` | `-p` | Argument | `.` | Target project directory. |
| `--overwrite` | `-o` | Flag | `false` | Overwrite an existing `.dartalyzer/config.json`. |
| `--json` | `-j` | Flag | `false` | Output JSON summary. |
| `--verbose` | `-ver` | Flag | `false` | Verbose logging to `stderr`. |

---

### `index`

Builds or incrementally reconciles the persistent SQLite index (`.dart_tool/dartalyzer/index.db`).

```bash
dartalyzer index [-p <dir>] [--force|-f] [--include-generated|-g | --no-include-generated] [-j] [-ver] [-h]
```

| Option | Abbreviation | Type | Default | Description |
| ------ | ------------ | ---- | ------- | ----------- |
| `--path` | `-p` | Argument | `.` | Target project directory. |
| `--force` | `-f` | Flag | `false` | Force a full index rebuild from scratch. |
| `--include-generated` | `-g` | Negatable flag | Config default (`false`) | Override whether generated Dart files (`*.g.dart`, etc.) are indexed (`--no-include-generated` to disable). |
| `--json` | `-j` | Flag | `false` | Output JSON reconciliation metrics. |
| `--verbose` | `-ver` | Flag | `false` | Verbose logging to `stderr`. |

---

### `status`

Inspects operational health across `.dartalyzer/config.json` and `.dart_tool/dartalyzer/index.db`.

```bash
dartalyzer status [-p <dir>] [-j] [-ver] [-h]
```

| Option | Abbreviation | Type | Default | Description |
| ------ | ------------ | ---- | ------- | ----------- |
| `--path` | `-p` | Argument | `.` | Target project directory. |
| `--json` | `-j` | Flag | `false` | Output JSON health status. |
| `--verbose` | `-ver` | Flag | `false` | Verbose logging to `stderr`. |

---

### `watch`

Starts a live reactive filesystem watcher that debounces file-change bursts and incrementally reconciles the index. Press `Ctrl+C` (`SIGINT`) to terminate cleanly.

```bash
dartalyzer watch [-p <dir>] [--debounce|-d <ms>] [-j] [-ver] [-h]
```

| Option | Abbreviation | Type | Default | Description |
| ------ | ------------ | ---- | ------- | ----------- |
| `--path` | `-p` | Argument | `.` | Target project directory. |
| `--debounce` | `-d` | Argument | `250` | Debounce window in milliseconds for rapid file event bursts. |
| `--json` | `-j` | Flag | `false` | Stream JSON-encoded watcher events (NDJSON). |
| `--verbose` | `-ver` | Flag | `false` | Verbose logging to `stderr`. |

---

### `docs`

Generates structured Markdown documentation from the analyzed project model.

```bash
dartalyzer docs [-p <dir>] [--out|-o <dir>] [-j] [-ver] [-h]
```

| Option | Abbreviation | Type | Default | Description |
| ------ | ------------ | ---- | ------- | ----------- |
| `--path` | `-p` | Argument | `.` | Target project directory. |
| `--out` | `-o` | Argument | `.dartalyzer/docs/` | Custom output directory for generated documentation. |
| `--json` | `-j` | Flag | `false` | Output JSON summary. |
| `--verbose` | `-ver` | Flag | `false` | Verbose logging to `stderr`. |

---

### `clean`

Safely removes generated index and cache artifacts under `.dart_tool/dartalyzer/`.

```bash
dartalyzer clean [-p <dir>] [--docs|-d] [-j] [-ver] [-h]
```

| Option | Abbreviation | Type | Default | Description |
| ------ | ------------ | ---- | ------- | ----------- |
| `--path` | `-p` | Argument | `.` | Target project directory. |
| `--docs` | `-d` | Flag | `false` | Also remove generated documentation under `.dartalyzer/docs/`. |
| `--json` | `-j` | Flag | `false` | Output JSON cleanup summary. |
| `--verbose` | `-ver` | Flag | `false` | Verbose logging to `stderr`. |

---

### `query`

Queries code intelligence from `.dart_tool/dartalyzer/index.db`. Requires an existing index (run `dartalyzer index` first).

```bash
dartalyzer query <subcommand> [arguments] [flags]
```

Running `dartalyzer query` without a subcommand prints available subcommands (or JSON metadata with `-j`).

#### `query search`

Performs SQLite FTS5 BM25 lexical search across indexed symbols, signatures, and doc comments.

```bash
dartalyzer query search -q <term> [-l <limit>] [-p <dir>] [-j] [-ver] [-h]
```

| Option | Abbreviation | Required | Default | Description |
| ------ | ------------ | -------- | ------- | ----------- |
| `--query` | `-q` | Yes | — | Lexical search pattern or query term. |
| `--limit` | `-l` | No | `20` | Maximum number of results to return. |

#### `query symbol`

Looks up symbol declarations by name or canonical `SymbolId`.

```bash
dartalyzer query symbol -n <name-or-symbol-id> [-p <dir>] [-j] [-ver] [-h]
```

| Option | Abbreviation | Required | Default | Description |
| ------ | ------------ | -------- | ------- | ----------- |
| `--name` | `-n` | Yes | — | Symbol name or canonical `SymbolId`. |

#### `query callers`

Finds caller symbols and discrete call sites targeting a symbol.

```bash
dartalyzer query callers -t <target> [-l <limit>] [-p <dir>] [-j] [-ver] [-h]
```

| Option | Abbreviation | Required | Default | Description |
| ------ | ------------ | -------- | ------- | ----------- |
| `--target` | `-t` | Yes | — | Target symbol name or canonical `SymbolId`. |
| `--limit` | `-l` | No | `100` | Maximum callers/call sites to return. |

#### `query callees`

Finds callee symbols invoked by a caller symbol.

```bash
dartalyzer query callees -c <caller> [-l <limit>] [-p <dir>] [-j] [-ver] [-h]
```

#### `query references`

Finds all incoming semantic references (calls, reads, writes, tear-offs, instantiations, type references, inheritance, annotations) targeting a symbol.

```bash
dartalyzer query references -t <target> [-k <kinds>] [-l <limit>] [-p <dir>] [-j] [-ver] [-h]
```

| Option | Abbreviation | Required | Default | Description |
| ------ | ------------ | -------- | ------- | ----------- |
| `--target` | `-t` | Yes | — | Target symbol name, qualified name (e.g. `Class.member`), or canonical `SymbolId`. |
| `--kind` | `-k` | No | — | Optional comma-separated relationship kinds (e.g. `calls,references,instantiates,implements`). |
| `--limit` | `-l` | No | `100` | Maximum referencers/reference sites to return. |

| Option | Abbreviation | Required | Default | Description |
| ------ | ------------ | -------- | ------- | ----------- |
| `--caller` | `-c` | Yes | — | Caller symbol name or canonical `SymbolId`. |
| `--limit` | `-l` | No | `100` | Maximum callees to return. |

#### `query hierarchy`

Traverses class inheritance and interface implementations (superclass, subclasses, implementations).

```bash
dartalyzer query hierarchy -s <symbol> [-p <dir>] [-j] [-ver] [-h]
```

| Option | Abbreviation | Required | Default | Description |
| ------ | ------------ | -------- | ------- | ----------- |
| `--symbol` | `-s` | Yes | — | Class or interface name or canonical `SymbolId`. |

#### `query diagnostics`

Queries compiler and analyzer diagnostics from the index.

```bash
dartalyzer query diagnostics [-s <severity>] [-f <file>] [-l <limit>] [-p <dir>] [-j] [-ver] [-h]
```

| Option | Abbreviation | Required | Default | Description |
| ------ | ------------ | -------- | ------- | ----------- |
| `--severity` | `-s` | No | All | Filter by severity: `error`, `warning`, `info`, or `lint`. |
| `--file` | `-f` | No | All | Filter by project-relative file path. |
| `--limit` | `-l` | No | `100` | Maximum diagnostics to return. |

#### `query stats`

Displays aggregate entity statistics from the persistent index.

```bash
dartalyzer query stats [-p <dir>] [-j] [-ver] [-h]
```

---

### `mcp`

Starts a Model Context Protocol (MCP) newline-delimited UTF-8 JSON-RPC 2.0 server over `stdin`/`stdout`.

```bash
dartalyzer mcp [-p <dir>] [-ver] [-h]
```

| Option | Abbreviation | Type | Default | Description |
| ------ | ------------ | ---- | ------- | ----------- |
| `--path` | `-p` | Argument | `.` | Target Dart or Flutter project directory. |
| `--verbose` | `-ver` | Flag | `false` | Verbose logging to `stderr` (never `stdout`). |

Runtime guarantees:
- **Strict `stdout` isolation:** Only JSON-RPC 2.0 frames are written to `stdout`. All `package:logging` records, redirected `print()` calls, and startup errors go exclusively to `stderr`.
- **Graceful shutdown:** Exits cleanly on `SIGINT`, `SIGTERM`, or `stdin` EOF.

---

## 5. MCP Server Integration (`dartalyzer mcp`)

### Client Configuration Examples

With a compiled binary:

```json
{
  "mcpServers": {
    "dartalyzer": {
      "command": "/path/to/dartalyzer",
      "args": ["mcp", "-p", "/path/to/your_dart_project"]
    }
  }
}
```

Or running directly from the Dartalyzer checkout via `dart run`:

```json
{
  "mcpServers": {
    "dartalyzer": {
      "command": "dart",
      "args": [
        "run",
        "/path/to/dartalyzer/bin/dartalyzer.dart",
        "mcp",
        "-p",
        "/path/to/your_dart_project"
      ]
    }
  }
}
```

### Supported Protocol Versions

- `2025-03-26` *(preferred / latest)*
- `2024-11-05`

### MCP Lifecycle & Index Freshness

1. Client sends `initialize`, receives `serverInfo` (`name: "dartalyzer"`, `version: "0.1.0"`), and sends `notifications/initialized`.
2. If no index exists yet on disk, index-backed tools and `dartalyzer://index/stats` return JSON-RPC error `-32010` (`INDEX_NOT_FOUND`). Call **`dartalyzer_reconcile`** to build the index.
3. Every index-backed response includes an `index` freshness envelope (`index.is_stale`, `index.freshness`). If files changed on disk since the last index commit, `index.is_stale` is `true`; call **`dartalyzer_reconcile`** to bring the index up to date.

### MCP Tools (`9`)

Admin/lifecycle mutations (`init`, `clean`, `docs`) and source edits are intentionally excluded from MCP.

| Tool | Description | Parameters |
| ---- | ----------- | ---------- |
| `dartalyzer_get_project_context` | Project topology, SDK constraints, source roots, dependency counts, and index status | *(none)* |
| `dartalyzer_search_symbols` | FTS5 BM25 lexical search across symbols, signatures, and doc comments | `query` *(string, required)*, `limit` *(int `1..200`, default `20`)*, `offset` *(int `0..10000`, default `0`)* |
| `dartalyzer_get_symbol` | Look up declarations by name, qualified name (`Class.member`), or canonical `SymbolId` | `symbol` *(string, required)* |
| `dartalyzer_get_callers` | Find caller declarations and discrete call/access sites targeting a symbol | `target` *(string, required)*, `limit` *(int `1..500`, default `100`)*, `offset` *(int `0..10000`, default `0`)* |
| `dartalyzer_get_callees` | Find callee declarations invoked by a caller symbol | `caller` *(string, required)*, `limit` *(int `1..500`, default `100`)*, `offset` *(int `0..10000`, default `0`)* |
| `dartalyzer_get_references` | Find all incoming semantic references (calls, reads, writes, tear-offs, instantiations, types, hierarchy, annotations) targeting a symbol | `target` *(string, required)*, `kinds` *(string[])*, `limit` *(int `1..500`, default `100`)*, `offset` *(int `0..10000`, default `0`)* |
| `dartalyzer_get_type_hierarchy` | Traverse superclass, direct subclasses, and interface implementations | `symbol` *(string, required)*, `limit` *(int `1..500`, default `100`)*, `offset` *(int `0..10000`, default `0`)* |
| `dartalyzer_get_diagnostics` | Query compiler/analyzer diagnostics | `severity` *(`error` \| `warning` \| `info` \| `lint`)*, `file_path` *(string)*, `limit` *(int `1..500`, default `100`)*, `offset` *(int `0..10000`, default `0`)* |
| `dartalyzer_reconcile` | Build a missing index or incrementally reconcile disk changes into SQLite | `path_hints` *(string[])*, `force` *(bool, default `false`)*, `include_generated` *(bool)* |

### MCP Resources (`3`)

All resources return `mimeType: "application/json"`.

| URI | Description |
| --- | ----------- |
| `dartalyzer://context/project` | Project identity, SDK constraints, workspace layout, source roots, and live index freshness |
| `dartalyzer://context/dependencies` | Resolved direct, dev, transitive, and workspace package dependencies |
| `dartalyzer://index/stats` | Aggregate SQLite entity counts, file counts, generation metadata, and live freshness *(returns `-32010` if unindexed)* |

### JSON-RPC / MCP Error Codes

| Code | Meaning |
| ---- | ------- |
| `-32700` | Parse error (invalid JSON or invalid UTF-8) |
| `-32600` | Invalid JSON-RPC 2.0 request |
| `-32601` | Method not found |
| `-32602` | Invalid params / unknown tool / schema validation error |
| `-32603` | Internal server error |
| `-32000` | Server not initialized (`initialize` must be called first) |
| `-32002` | Resource URI not found |
| `-32010` | Persistent SQLite index not found on disk (`dartalyzer_reconcile` required) |
| `-32011` | Index database locked by another writer |
| `-32012` | Index database corrupted or incompatible schema |
| `-32013` | Index SQL or FTS5 query failed |
| `-32014` | Project discovery, manifest, or configuration error |
| `-32015` | Coordinator lifecycle or filesystem access failure |

### Minimal `stdio` JSON-RPC Example

```json
{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-03-26","clientInfo":{"name":"example","version":"1.0.0"}}}
{"jsonrpc":"2.0","method":"notifications/initialized"}
{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"dartalyzer_reconcile","arguments":{}}}
{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"dartalyzer_search_symbols","arguments":{"query":"AuthService","limit":10}}}
```

---

## 6. Configuration (`.dartalyzer/config.json`) & Artifacts

Running `dartalyzer init` creates `.dartalyzer/config.json` with these defaults:

```json
{
  "includeGenerated": false,
  "excludeDirectories": [],
  "generatedSuffixes": [],
  "debounceMilliseconds": 250,
  "generateDocumentation": true
}
```

| Field | Type | Default | Description |
| ----- | ---- | ------- | ----------- |
| `includeGenerated` | `bool` | `false` | Include generated Dart files (`*.g.dart`, `*.freezed.dart`, etc.) in analysis and indexing. |
| `excludeDirectories` | `string[]` | `[]` | Additional directory names to exclude from traversal and indexing. |
| `generatedSuffixes` | `string[]` | `[]` | Additional filename suffixes to classify as generated Dart files. |
| `debounceMilliseconds` | `int` | `250` | Watcher debounce duration in milliseconds (must be `> 0`). |
| `generateDocumentation` | `bool` | `true` | Automatically generate Markdown documentation under `.dartalyzer/docs/`. |

### Project Artifacts

| Path | Purpose | Version control |
| ---- | ------- | --------------- |
| `.dartalyzer/config.json` | Project-level Dartalyzer configuration | Commit if shared across team |
| `.dartalyzer/docs/` | Generated Markdown project documentation | Optional |
| `.dart_tool/dartalyzer/index.db` | Persistent SQLite + FTS5 index | Ignore (already under `.dart_tool/`) |

---

## 7. Exit Codes

| Code | Name | Meaning |
| ---- | ---- | ------- |
| `0` | `success` | Successful termination |
| `1` | `error` | General catch-all error |
| `64` | `usage` | Command-line usage error (invalid options, unknown commands) |
| `65` | `dataError` | Input data incorrect or index corrupted |
| `66` | `noInput` | Input file or directory missing or unreadable |
| `69` | `unavailable` | Service or resource unavailable |
| `70` | `software` | Internal software error or unexpected exception |
| `74` | `ioError` | Operating system or I/O error |

---

## 8. Programmatic Dart API Quick Start

`DartalyzerCoordinator` is the unified public facade exported by `package:dartalyzer/dartalyzer.dart`:

```dart
import 'package:dartalyzer/dartalyzer.dart';

Future<void> main() async {
  final coordinator = await DartalyzerCoordinator.open('.');
  try {
    // Build or reconcile the persistent index
    await coordinator.index();

    // Open read-only index handle for queries
    final index = await coordinator.openIndex();
    try {
      final hits = await index.searchLexical('AuthService');
      for (final hit in hits) {
        print('${hit.symbol.name} (rank: ${hit.rank})');
      }
    } finally {
      await index.close();
    }
  } finally {
    await coordinator.close();
  }
}
```
