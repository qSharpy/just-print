import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';
import 'package:just_print/l10n/l10n.dart';

void main() {
  Map<String, Object?> read(String code) =>
      jsonDecode(File('lib/l10n/app_$code.arb').readAsStringSync()) as Map<String, Object?>;
  final english = read('en');
  final keys = english.keys.where((k) => !k.startsWith('@')).toSet();

  for (final locale in AppLocalizations.supportedLocales) {
    final code = locale.languageCode;
    // A missing text would quietly show up in English.
    test('$code has every text, with the same blanks to fill in', () {
      final texts = read(code);
      expect(texts.keys.where((k) => !k.startsWith('@')).toSet(), keys);
      for (final k in keys) {
        final blanks = (english['@$k'] as Map?)?['placeholders'] as Map? ?? const {};
        for (final blank in blanks.keys) {
          expect(texts[k], contains('{$blank'), reason: k);
        }
      }
    });

    test('$code is known to Android and iOS', () {
      expect(File('android/app/src/main/res/xml/locales_config.xml').readAsStringSync(), contains('"$code"'));
      expect(File('ios/Runner/Info.plist').readAsStringSync(), contains('<string>$code</string>'));
      expect(
        File('ios/Runner.xcodeproj/project.pbxproj').readAsStringSync(),
        contains('$code.lproj/InfoPlist.strings'),
      );
      expect(File('ios/Runner/$code.lproj/InfoPlist.strings').existsSync(), true);
    });
  }

  test('Romanian numbers', () {
    final l = lookupAppLocalizations(const Locale('ro'));
    expect([1, 2, 19, 20, 101, 120].map(l.pageCount), [
      '1 pagină', '2 pagini', '19 pagini', '20 de pagini', '101 pagini', '120 de pagini', //
    ]);
    expect(l.copyCount(1), '1 exemplar');
  });
}
