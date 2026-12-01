import 'dart:io';

import 'gate_engine.dart';

/// Language of the one-line gate summary.
enum SummaryLanguage {
  /// English wording.
  en,

  /// German wording.
  de,
}

/// Picks the summary language from the POSIX locale variables
/// (`LC_ALL` > `LC_MESSAGES` > `LANG`), falling back to [platformLocale].
///
/// German only for `de*` locales; everything else (including `C`/`POSIX`,
/// unset or unknown) is English, like the rest of the CLI output.
SummaryLanguage resolveSummaryLanguage(
  Map<String, String> environment, {
  String? platformLocale,
}) {
  for (final key in const ['LC_ALL', 'LC_MESSAGES', 'LANG']) {
    final value = environment[key];
    if (value != null && value.isNotEmpty) return _fromLocale(value);
  }
  return _fromLocale(platformLocale ?? '');
}

SummaryLanguage _fromLocale(String locale) {
  final lower = locale.toLowerCase();
  return lower == 'de' ||
          lower.startsWith('de_') ||
          lower.startsWith('de-') ||
          lower.startsWith('de.')
      ? SummaryLanguage.de
      : SummaryLanguage.en;
}

/// The language for the current process.
SummaryLanguage currentSummaryLanguage() {
  String? platform;
  try {
    platform = Platform.localeName;
  } on Object {
    platform = null;
  }
  return resolveSummaryLanguage(Platform.environment, platformLocale: platform);
}

/// Summary of an absolute gate run.
String absoluteSummaryLine(int count, bool passed, SummaryLanguage lang) {
  switch (lang) {
    case SummaryLanguage.de:
      return 'loam gate --absolute: $count '
          '${count == 1 ? 'Finding' : 'Findings'} '
          '— ${passed ? 'grün' : 'rot'}.';
    case SummaryLanguage.en:
      return 'loam gate --absolute: $count finding${count == 1 ? '' : 's'} '
          '— ${passed ? 'green' : 'red'}.';
  }
}

/// Summary of a ratchet gate run.
String ratchetSummaryLine(GateResult result, SummaryLanguage lang) {
  final passed = result.passed;
  switch (lang) {
    case SummaryLanguage.de:
      return 'loam gate: ${result.newCount} neu, '
          '${result.keptCount} eingefroren, '
          '${result.fixedCount} gefixt '
          '— ${passed ? 'grün' : 'rot'}.';
    case SummaryLanguage.en:
      return 'loam gate: ${result.newCount} new, '
          '${result.keptCount} frozen, '
          '${result.fixedCount} fixed '
          '— ${passed ? 'green' : 'red'}.';
  }
}
