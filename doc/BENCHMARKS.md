# Dartalyzer Benchmarks

This report summarizes measured performance, token efficiency, memory stability, and MCP protocol comparisons for **Dartalyzer `1.0.0`**.

---

## 1. Official `dart mcp-server` (`Dart 3.14.0`) vs. `dartalyzer mcp` (`1.0.0` Native)

### Methodology

- **Environment:** Apple Silicon (`macos/arm64`), `Dart SDK 3.14.0 (stable)`
- **Target Codebase:** Isolated temporary copy of the `dartalyzer` repository (`192` Dart source files)
- **Invocation:**
  - `dart mcp-server`: Raw Dart SDK binary (`dart mcp-server`, no `fvm` wrapper overhead), both default (`14` tools) and `--disable flutter` (`10` tools)
  - `dartalyzer mcp`: Compiled `1.0.0` native AOT bundle (`dart build cli`) against a pre-indexed workspace (one-time cold `dartalyzer index`: `3,000.9 ms`)
- **Transport:** Live JSON-RPC 2.0 over `stdio` (`initialize` → `tools/list` → tool calls)

### Measured Latency, Context Overhead & Memory

| Metric | Official `dart mcp-server` (`3.14.0`) | `dartalyzer mcp` (`1.0.0` native) | Comparison |
| --- | --- | --- | --- |
| **Cold startup (`initialize`)** | `1,250.7 ms` (default)<br>`927.2 ms` (`--disable flutter`) | **`51.3 ms`** | **~24x faster** |
| **Tool schema overhead** (`tools/list` injected per turn) | `19,873 B` (**~4,968 tokens**, 14 tools)<br>`12,330 B` (~3,082 tokens, `--disable flutter`) | **`4,340 B` (~1,085 tokens, 8 tools)** | **~78% fewer schema tokens** |
| **MCP Resources** | `0` | **`3`** (`context`, `dependencies`, `stats`) | Built-in project URIs |
| **1st Diagnostics call (new session)** | `2,392.0 ms` (`analyze_files`) | **`22.0 ms`** (`get_diagnostics` from SQLite)* | **~109x faster** |
| **Warm Diagnostics call** | **`1.4 ms`** (`analyze_files`) | `18.8 ms` (`get_diagnostics` + freshness check) | Official server caches in RAM |
| **Symbol lookup (`DartalyzerCoordinator`)** | `2,616.4 ms` (`lsp resolveWorkspaceSymbol`, `700 B`) | **`20.2 ms`** (`get_symbol`, `1,082 B`)<br>**`21.3 ms`** (`search_symbols` FTS5 BM25) | **~129x faster**, includes signatures & docstrings |
| **Call graph (`get_callers` for `reconcile`)** | Not available | **`21.0 ms`** | Unique to Dartalyzer |
| **Type hierarchy (`DartalyzerIndex`)** | Not available | **`18.8 ms`** (`1,054 B`) | Unique to Dartalyzer |
| **Project & dependency topology** | Not available | **`18.6 ms`** (`1,470 B`) | Unique to Dartalyzer |
| **Clean reconcile** | — | **`31.8 ms`** | SHA-256 disk verification |
| **Re-check after 1-file edit** | **`2.2 ms`** (analyzer warm from boot) | `2,836.1 ms` (1st edit in session — lazy analyzer init)<br>`54.6 ms` median once warm (see §3) | Lazy analyzer startup avoids RAM/boot cost on read-only sessions |
| **Process tree peak RSS (after analysis)** | `894.8 MB` | **`538.8 MB`** *(lower before first `reconcile`)* | **~40% lower peak RSS** |

*\*Backed by a one-time cold `dartalyzer index` (`3,000.9 ms` on `192` files), persisted across all subsequent MCP sessions in `.dart_tool/dartalyzer/index.db`.*

### Capability Matrix

| Capability | Official `dart mcp-server` | `dartalyzer mcp` |
| --- | --- | --- |
| Persistent cross-session SQLite3 + FTS5 index (CamelCase BM25 search) | No | **Yes** |
| Call graph (`get_callers` / `get_callees`) & `get_type_hierarchy` | No | **Yes** |
| Structured project topology, dependencies & index freshness metadata | No | **Yes** |
| Standalone CLI (`--json`) & embeddable Dart library API | No | **Yes** |
| 100% offline / zero network egress (read queries work without Dart SDK) | No | **Yes** |
| **Live Flutter/Dart runtime inspection** (`widget_inspector`, `hot_reload`, `hot_restart`, `get_runtime_errors`, `vm_service`, `flutter_driver_command`) | **Yes** | No |
| **SDK tooling & package actions** (`pub`, `pub_dev_search`, `read_package_uris`, `rip_grep_packages`, `dart_format`, `dart_fix`, `run_tests`) | **Yes** | No |
| **Exact cursor `hover` & `signatureHelp`** | **Yes** (`lsp`) | No |

### Takeaway: Complementary Tools

- Use **`dartalyzer mcp`** as your **fast, low-token architectural & code-intelligence brain** (symbol search, signatures, docstrings, callers/callees, type hierarchies, dependency topology, persistent cross-session diagnostics).
- Use **`dart mcp-server`** when you need **live Flutter runtime control** (`hot_reload`, `widget_inspector`, `get_runtime_errors`, `run_tests`, `pub`).

---

## 2. LLM Token Efficiency (vs. Raw Files & Grep)

Measured on the `dartalyzer` repository comparing raw file/grep agent exploration against precision SQLite/AST queries:

| Scenario | Baseline (Raw Files / Grep) | Dartalyzer (AST & Index) | Tokens Saved | Reduction |
| --- | --- | --- | --- | --- |
| **1. Symbol & Doc Discovery** (`DartalyzerCoordinator`) | `7,525` tokens | `167` tokens | `7,358` | **97.8%** |
| **2. Caller Impact Graph** (`reconcile`, 7 callers / 6 files) | `22,115` tokens | `486` tokens | `21,629` | **97.8%** |
| **3. Type Hierarchy Traversal** (`DartalyzerIndex`) | `10,459` tokens | `78` tokens | `10,381` | **99.3%** |
| **4. Dependency Topology** (12 declared dependencies) | `5,420` tokens | `385` tokens | `5,035` | **92.9%** |
| **Total Cumulative** | **`45,519` tokens** | **`1,116` tokens** | **`44,403`** | **97.5%** |

---

## 3. 100k+ LOC Scale & Sustained `watch` Memory Stability

Measured on a synthetic multi-layer project of **`1,000` Dart files / `111,829` LOC** (`macos/arm64`, `Dart 3.14.0`):

| Benchmark Metric | Measured Value | Target / Budget |
| --- | --- | --- |
| **Cold full index** (`1,000` files / `111,829` LOC) | `7,689 ms` (`130.1` files/sec) | Baseline |
| **Local-scope incremental reconcile** (private implementation edit) | **`54.6 ms` median** (`65.0 ms` p95) | `< 500 ms` |
| **Dependent-scope incremental reconcile** (public API signature change) | **`60.36 ms` median** (`72.0 ms` p95) | `< 500 ms` |
| **Sustained `watch` memory stability** (`91` edit-reconcile cycles over `30 s`) | **`+1.42 MB` post-warmup RSS delta** | Stable (zero leaks) |
