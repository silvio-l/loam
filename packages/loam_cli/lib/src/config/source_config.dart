/// One external finding source from `sources:` in `loam.yaml`: a SARIF file
/// another tool wrote before the run. loam only reads the file; it never
/// starts the tool.
class SourceConfig {
  /// Creates a [SourceConfig].
  const SourceConfig({required this.name, required this.sarif});

  /// The source's name: origin of its findings and prefix of their rule IDs
  /// (`<name>/<ruleId>`). Lowercase letters, digits, `-` and `_`; never
  /// `loam` or `analyzer`.
  final String name;

  /// Path of the SARIF file, project-relative POSIX (the loader resolves the
  /// value from `loam.yaml` against the directory of the file that names it).
  final String sarif;

  @override
  bool operator ==(Object other) =>
      other is SourceConfig && other.name == name && other.sarif == sarif;

  @override
  int get hashCode => Object.hash(name, sarif);

  @override
  String toString() => '$name:$sarif';
}
