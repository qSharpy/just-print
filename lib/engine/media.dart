/// Paper sizes, in hundredths of a millimetre as IPP counts them.
library;

import '../l10n/l10n.dart';

class Paper {
  const Paper(this.keyword, this.label, this.width, this.height);

  /// The PWG self-describing name, for example iso_a4_210x297mm.
  final String keyword;
  final String label;
  final int width, height;

  /// Most sizes have the same name in every language.
  String name(AppLocalizations l) => keyword == 'iso_dl_110x220mm' ? l.paperEnvelopeDl : label;

  double get aspect => width / height;

  String get size {
    String mm(int v) => v % 100 == 0 ? '${v ~/ 100}' : (v / 100).toStringAsFixed(1).replaceAll('.0', '');
    return '${mm(width)} × ${mm(height)} mm';
  }

  static const a4 = Paper('iso_a4_210x297mm', 'A4', 21000, 29700);
  static const known = [
    a4,
    Paper('iso_a5_148x210mm', 'A5', 14800, 21000),
    Paper('iso_a6_105x148mm', 'A6', 10500, 14800),
    Paper('iso_a3_297x420mm', 'A3', 29700, 42000),
    Paper('na_super-b_13x19in', 'A3+', 33020, 48260),
    Paper('na_index-4x6_4x6in', '10 × 15 cm', 10160, 15240),
    Paper('na_5x7_5x7in', '13 × 18 cm', 12700, 17780),
    Paper('na_govt-letter_8x10in', '20 × 25 cm', 20320, 25400),
    Paper('na_letter_8.5x11in', 'Letter', 21590, 27940),
    Paper('na_legal_8.5x14in', 'Legal', 21590, 35560),
    Paper('jis_b5_182x257mm', 'B5 (JIS)', 18200, 25700),
    Paper('iso_b5_176x250mm', 'B5', 17600, 25000),
    Paper('iso_dl_110x220mm', 'DL envelope', 11000, 22000),
  ];

  /// Finds or reads a paper from the name a printer reports; null for ranges, rolls and
  /// names that carry no size.
  static Paper? fromKeyword(String keyword) {
    if (RegExp(r'^(custom_)?(min|max)|_(min|max)_|^roll|^custom').hasMatch(keyword)) return null;
    final m = RegExp(r'_([0-9.]+)x([0-9.]+)(mm|in)$').firstMatch(keyword);
    if (m == null) return null;
    final a = double.tryParse(m[1]!), b = double.tryParse(m[2]!);
    if (a == null || b == null || a <= 0 || b <= 0) return null;
    final unit = m[3] == 'mm' ? 100 : 2540;
    final width = (a * unit).round(), height = (b * unit).round();
    for (final p in known) {
      if ((p.width - width).abs() <= 60 && (p.height - height).abs() <= 60) {
        return p.keyword == keyword ? p : Paper(keyword, p.label, width, height);
      }
    }
    final raw = keyword.split('_')[1].replaceAll('-', ' ');
    if (raw.length < 3) return Paper(keyword, '${a.round()} × ${b.round()} ${m[3]}', width, height);
    return Paper(keyword, raw[0].toUpperCase() + raw.substring(1), width, height);
  }
}
