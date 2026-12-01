import 'package:yaml/yaml.dart';

/// The `pubspec.yaml` section a dependency is declared in.
enum DependencySection {
  /// `dependencies:`
  dependencies('dependencies'),

  /// `dev_dependencies:`
  devDependencies('dev_dependencies'),

  /// `dependency_overrides:`
  dependencyOverrides('dependency_overrides');

  const DependencySection(this.yamlKey);

  /// The key as written in `pubspec.yaml`.
  final String yamlKey;
}

/// Where a dependency is resolved from.
enum DependencySourceKind {
  /// A package server (`pub.dev` or a `hosted:` URL), also the default form.
  hosted,

  /// A git repository (`git:`).
  git,

  /// A local directory (`path:`).
  path,

  /// A Flutter/Dart SDK package (`sdk:`).
  sdk,
}

/// One entry of a `pubspec.yaml` dependency section, read defensively.
class PubspecDependency {
  /// Creates a dependency entry.
  const PubspecDependency({
    required this.name,
    required this.section,
    required this.kind,
    required this.line,
    required this.column,
    this.version,
    this.hostedUrl,
    this.gitUrl,
    this.gitRef,
  });

  /// The package name (the key).
  final String name;

  /// The section the entry lives in.
  final DependencySection section;

  /// The source form.
  final DependencySourceKind kind;

  /// Version constraint text, `null` when absent or blank.
  final String? version;

  /// `hosted:` URL when one is given (string or `url:`).
  final String? hostedUrl;

  /// `git:` URL (string form or `url:`).
  final String? gitUrl;

  /// `git: ref:` when given.
  final String? gitRef;

  /// 1-based line of the package name key.
  final int line;

  /// 1-based column of the package name key.
  final int column;
}

/// The dependency-relevant part of a `pubspec.yaml`.
class PubspecModel {
  /// Creates a model.
  const PubspecModel({
    required this.name,
    required this.usesWorkspaceResolution,
    required this.workspaceMembers,
    required this.dependencies,
    this.publishTo,
  });

  /// `name:` of the package, if present.
  final String? name;

  /// `publish_to:` value, `null` when absent (= publishable on pub.dev).
  final String? publishTo;

  /// `resolution: workspace` is set.
  final bool usesWorkspaceResolution;

  /// Paths listed under `workspace:` (relative to the pubspec).
  final List<String> workspaceMembers;

  /// All dependency entries in file order (sections in declaration order).
  final List<PubspecDependency> dependencies;
}

/// Parses [source]; returns `null` for broken or non-map YAML. Never throws.
PubspecModel? parsePubspec(String source) {
  try {
    final doc = loadYamlNode(source);
    if (doc is! YamlMap) return null;
    return _read(doc);
  } catch (_) {
    return null;
  }
}

PubspecModel _read(YamlMap doc) {
  final deps = <PubspecDependency>[];
  for (final section in DependencySection.values) {
    final node = doc.nodes[section.yamlKey];
    if (node is! YamlMap) continue;
    for (final entry in node.nodes.entries) {
      final key = entry.key;
      if (key is! YamlScalar || key.value is! String) continue;
      try {
        deps.add(
          _readDependency(
            key.value as String,
            section,
            entry.value,
            key.span.start.line + 1,
            key.span.start.column + 1,
          ),
        );
      } catch (_) {}
    }
  }
  final workspace = doc['workspace'];
  return PubspecModel(
    name: doc['name'] is String ? doc['name'] as String : null,
    publishTo: doc['publish_to'] is String ? doc['publish_to'] as String : null,
    usesWorkspaceResolution: doc['resolution'] == 'workspace',
    workspaceMembers: [
      if (workspace is YamlList)
        for (final m in workspace)
          if (m is String) m,
    ],
    dependencies: deps,
  );
}

String? _text(Object? value) {
  if (value == null) return null;
  final t = value.toString().trim();
  return t.isEmpty ? null : t;
}

PubspecDependency _readDependency(
  String name,
  DependencySection section,
  YamlNode node,
  int line,
  int column,
) {
  PubspecDependency make(
    DependencySourceKind kind, {
    String? version,
    String? hostedUrl,
    String? gitUrl,
    String? gitRef,
  }) => PubspecDependency(
    name: name,
    section: section,
    kind: kind,
    line: line,
    column: column,
    version: version,
    hostedUrl: hostedUrl,
    gitUrl: gitUrl,
    gitRef: gitRef,
  );

  final value = node.value;
  if (value == null || value is String) {
    return make(DependencySourceKind.hosted, version: _text(value));
  }
  if (value is! YamlMap) return make(DependencySourceKind.hosted);

  final version = _text(value['version']);
  if (value.containsKey('sdk')) return make(DependencySourceKind.sdk);
  if (value.containsKey('path')) {
    return make(DependencySourceKind.path, version: version);
  }
  if (value.containsKey('git')) {
    final git = value['git'];
    if (git is YamlMap) {
      return make(
        DependencySourceKind.git,
        version: version,
        gitUrl: _text(git['url']),
        gitRef: _text(git['ref']),
      );
    }
    return make(DependencySourceKind.git, version: version, gitUrl: _text(git));
  }
  final hosted = value['hosted'];
  String? url;
  if (hosted is YamlMap) {
    url = _text(hosted['url']);
  } else {
    final t = _text(hosted);
    if (t != null && t.contains('://')) url = t;
  }
  return make(DependencySourceKind.hosted, version: version, hostedUrl: url);
}
