import '../protocol/mcp_handler_contracts.dart';
import '../session/mcp_project_session.dart';
import 'get_callees_tool.dart';
import 'get_callers_tool.dart';
import 'get_diagnostics_tool.dart';
import 'get_project_context_tool.dart';
import 'get_references_tool.dart';
import 'get_symbol_tool.dart';
import 'get_type_hierarchy_tool.dart';
import 'reconcile_tool.dart';
import 'search_symbols_tool.dart';

/// Builds the complete set of approved Dartalyzer MCP tools (`BR-011`).
///
/// Exposes read/query and reconciliation tools only; admin lifecycle commands
/// (`init`, `clean`, `docs`) and source mutations remain excluded.
List<McpToolHandler> createDefaultMcpTools(McpProjectSession session) {
  return [
    GetProjectContextTool(session),
    SearchSymbolsTool(session),
    GetSymbolTool(session),
    GetCallersTool(session),
    GetCalleesTool(session),
    GetReferencesTool(session),
    GetTypeHierarchyTool(session),
    GetDiagnosticsTool(session),
    ReconcileTool(session),
  ];
}
