import 'dart:core';
import 'dart:core' as core;

/// The scope in which a dependency was declared.
enum DependencyScope {
  /// A regular dependency (under `dependencies:`).
  dependency,

  /// A dev dependency (under `dev_dependencies:`).
  devDependency,

  /// A dependency override (under `dependency_overrides:`).
  override;

  @core.override
  String toString() => switch (this) {
    DependencyScope.dependency => 'dependency',
    DependencyScope.devDependency => 'dev_dependency',
    DependencyScope.override => 'override',
  };
}
