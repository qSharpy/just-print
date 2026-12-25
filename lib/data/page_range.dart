/// Reads and writes page choices such as "1-3, 5".
library;

/// Zero-based page numbers, or null when the text makes no sense.
Set<int>? parsePageRange(String text, int count) {
  final result = <int>{};
  final tidy = text.replaceAll(RegExp(r'\s*[-–]\s*'), '-');
  for (final part in tidy.split(RegExp(r'[,;\s]+')).where((s) => s.isNotEmpty)) {
    final m = RegExp(r'^(\d+)?(-)?(\d+)?$').firstMatch(part);
    if (m == null || (m[1] == null && m[3] == null)) return null;
    // A number too long to read is no page either.
    final from = int.tryParse(m[1] ?? '1'), last = int.tryParse(m[3] ?? '$count');
    if (from == null || last == null) return null;
    final to = m[2] == null ? from : last;
    if (from < 1 || to > count || from > to) return null;
    result.addAll([for (var i = from; i <= to; i++) i - 1]);
  }
  return result.isEmpty ? null : result;
}

String formatPageRange(Set<int> pages) {
  final sorted = pages.toList()..sort();
  final parts = <String>[];
  for (var i = 0; i < sorted.length;) {
    var j = i;
    while (j + 1 < sorted.length && sorted[j + 1] == sorted[j] + 1) {
      j++;
    }
    parts.add(i == j ? '${sorted[i] + 1}' : '${sorted[i] + 1}-${sorted[j] + 1}');
    i = j + 1;
  }
  return parts.join(', ');
}
