import '../../../engines/project_engine/models/project_structure_model.dart';
import '../models/project_context_manifest_model.dart';
import 'dependencies_renderer.dart';
import 'project_renderer.dart';
import 'structure_renderer.dart';

/// Coordinates rendering of Engine 1 Markdown documentation
/// (`project.md`, `structure.md`, `dependencies.md`) from a single
/// canonical [ProjectContextManifest].
final class MarkdownContextRenderer {
  /// The project metadata renderer for `project.md`.
  final ProjectRenderer projectRenderer;

  /// The structure tree renderer for `structure.md`.
  final StructureRenderer structureRenderer;

  /// The dependencies renderer for `dependencies.md`.
  final DependenciesRenderer dependenciesRenderer;

  const MarkdownContextRenderer({
    this.projectRenderer = const ProjectRenderer(),
    this.structureRenderer = const StructureRenderer(),
    this.dependenciesRenderer = const DependenciesRenderer(),
  });

  /// Renders `project.md`.
  String renderProject(ProjectContextManifest manifest) =>
      projectRenderer.render(manifest);

  /// Renders `structure.md`.
  String renderStructure(ProjectStructure structure) =>
      structureRenderer.render(structure);

  /// Renders `dependencies.md`.
  String renderDependencies(ProjectContextManifest manifest) =>
      dependenciesRenderer.render(
        manifest.dependencies,
        hasLockfile: manifest.project.tooling.hasPubspecLock,
      );
}
