import '../model/finding.dart';
import '../model/pubspec_dependencies.dart';
import 'pubspec_dependency_rule.dart';

/// Flags `dependency_overrides` entries in a package that can be published.
///
/// Rule ID: `dependency-overrides-in-published`
///
/// pub ignores overrides of a dependency for everybody who depends on the
/// package, so a published package that needs one is already broken for its
/// consumers — and for itself it hides the real, resolvable constraints.
///
/// Only publishable packages are checked (`publish_to` is not `none`, the same
/// test as `StackProfile.isPublishable`). Not reported: apps with
/// `publish_to: none`, a workspace root (`workspace:`) and workspace members
/// (`resolution: workspace`) — overrides are legitimate at that level.
class DependencyOverridesInPublishedRule extends PubspecDependencyRule {
  /// The stable rule ID.
  static const String ruleIdStatic = 'dependency-overrides-in-published';

  /// Creates the rule rooted at [projectRoot].
  const DependencyOverridesInPublishedRule({required super.projectRoot});

  @override
  String get ruleId => ruleIdStatic;

  @override
  bool appliesTo(PubspecModel model) =>
      model.publishTo != 'none' &&
      !model.usesWorkspaceResolution &&
      model.workspaceMembers.isEmpty;

  @override
  DependencyIssue? check(PubspecDependency dep, Set<String> workspaceMembers) {
    if (dep.section != DependencySection.dependencyOverrides) return null;
    return DependencyIssue(
      kind: 'override-in-published',
      severity: Severity.warning,
      message:
          '`${dep.name}` is overridden in `dependency_overrides` of a package '
          'that can be published — consumers never see the override.',
      remedy:
          'Remove the override and fix the constraint of `${dep.name}`, or '
          'set `publish_to: none` if this package is not meant for pub.dev.',
    );
  }
}
