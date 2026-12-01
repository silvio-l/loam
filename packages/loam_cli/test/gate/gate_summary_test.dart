import 'package:loam/src/gate/gate_summary.dart';
import 'package:test/test.dart';

void main() {
  group('resolveSummaryLanguage', () {
    test('de_DE locale gives German', () {
      expect(
        resolveSummaryLanguage({'LANG': 'de_DE.UTF-8'}),
        SummaryLanguage.de,
      );
    });
    test('en_US locale gives English', () {
      expect(
        resolveSummaryLanguage({'LANG': 'en_US.UTF-8'}),
        SummaryLanguage.en,
      );
    });
    test('LC_ALL beats LANG', () {
      expect(
        resolveSummaryLanguage({'LC_ALL': 'en_US', 'LANG': 'de_DE'}),
        SummaryLanguage.en,
      );
    });
    test('falls back to the platform locale, then English', () {
      expect(
        resolveSummaryLanguage({}, platformLocale: 'de_AT'),
        SummaryLanguage.de,
      );
      expect(resolveSummaryLanguage({}), SummaryLanguage.en);
      expect(resolveSummaryLanguage({'LANG': 'C'}), SummaryLanguage.en);
    });
  });

  test('absolute summary follows the language', () {
    expect(
      absoluteSummaryLine(2, true, SummaryLanguage.en),
      'loam gate --absolute: 2 findings — green.',
    );
    expect(
      absoluteSummaryLine(1, false, SummaryLanguage.de),
      'loam gate --absolute: 1 Finding — rot.',
    );
  });
}
