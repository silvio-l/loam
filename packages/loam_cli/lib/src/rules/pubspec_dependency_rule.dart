import 'dart:io';

import 'package:path/path.dart' as p;

import '../loader/project_loader.dart';
import '../model/finding.dart';
import '../model/fingerprint.dart';
import '../model/project_path.dart';
import '../model/pubspec_dependencies.dart';
import 'rule.dart';

/// One problem a supply-chain rule found on a [PubspecDependency].
class DependencyIssue {
  /// Creates an issue; [kind] is the semantic anchor part, e.g. `no-constraint`.
  const DependencyIssue({
    required this.kind,
    required this.severity,
    required this.message,
    required this.remedy,
  });

  /// Short stable kind used in [Finding.kind] and the fingerprint.
  final String kind;

  /// Severity of the finding.
  final Severity severity;

  /// What is wrong.
  final String message;

  /// How to fix it.
  final String remedy;
}

/// Shared base of the pubspec supply-chain rules (no Dart source is read).
///
/// Reads `<projectRoot>/pubspec.yaml` and, for a workspace root, the member
/// pubspecs listed under `workspace:`. Broken YAML or an unreadable file
/// yields no finding and never throws. The fingerprint anchor is
/// `section:package:kind` — independent of line, column and constraint text.
abstract class PubspecDependencyRule implements ResolutionFreeRule {
  /// Creates the rule rooted at [projectRoot].
  const PubspecDependencyRule({required this.projectRoot});

  /// Absolute path of the project being analysed.
  final String projectRoot;

  @override
  RuleCategory get category => RuleCategory.slop;

  /// Whether the rule looks at [model] at all (default: every pubspec).
  bool appliesTo(PubspecModel model) => true;

  /// The problem with [dep], or `null` when it is fine.
  ///
  /// [workspaceMembers] holds the package names of the surrounding workspace.
  DependencyIssue? check(PubspecDependency dep, Set<String> workspaceMembers);

  @override
  List<Finding> run(ProjectLoadResult result) {
    final findings = <Finding>[];
    try {
      final members = _workspaceMemberNames(projectRoot);
      for (final path in _pubspecPaths(projectRoot)) {
        final model = _readModel(path);
        if (model == null || !appliesTo(model)) continue;
        final relative = projectRelativePosixPath(path, projectRoot);
        for (final dep in model.dependencies) {
          final issue = check(dep, members);
          if (issue == null) continue;
          findings.add(
            Finding(
              ruleId: ruleId,
              severity: issue.severity,
              filePath: relative,
              line: dep.line,
              column: dep.column,
              message: issue.message,
              kind: issue.kind,
              remedy: issue.remedy,
              fingerprint: computeFingerprint(
                ruleId: ruleId,
                relativePath: relative,
                semanticAnchor:
                    '${dep.section.yamlKey}:${dep.name}:${issue.kind}',
              ),
            ),
          );
        }
      }
    } catch (_) {}
    return findings;
  }
}

PubspecModel? _readModel(String path) {
  try {
    final file = File(path);
    if (!file.existsSync()) return null;
    return parsePubspec(file.readAsStringSync());
  } catch (_) {
    return null;
  }
}

/// The root pubspec plus the members it lists under `workspace:`.
List<String> _pubspecPaths(String root) {
  final rootFile = p.join(root, 'pubspec.yaml');
  final model = _readModel(rootFile);
  if (model == null) return const [];
  return [
    rootFile,
    for (final member in model.workspaceMembers)
      if (!member.contains('*') && !member.contains('..'))
        p.join(root, member, 'pubspec.yaml'),
  ];
}

/// Package names of the workspace this project belongs to (own members and,
/// when the project is itself a member, those of the enclosing root).
Set<String> _workspaceMemberNames(String root) {
  final names = <String>{};
  void addMembersOf(String dir, PubspecModel model) {
    if (model.name != null) names.add(model.name!);
    for (final member in model.workspaceMembers) {
      if (member.contains('*') || member.contains('..')) continue;
      final name = _readModel(p.join(dir, member, 'pubspec.yaml'))?.name;
      if (name != null) names.add(name);
    }
  }

  final own = _readModel(p.join(root, 'pubspec.yaml'));
  if (own == null) return names;
  addMembersOf(root, own);
  if (own.usesWorkspaceResolution) {
    var dir = root;
    for (var i = 0; i < 6; i++) {
      final parent = p.dirname(dir);
      if (parent == dir) break;
      dir = parent;
      final model = _readModel(p.join(dir, 'pubspec.yaml'));
      if (model != null && model.workspaceMembers.isNotEmpty) {
        addMembersOf(dir, model);
        break;
      }
    }
  }
  return names;
}
