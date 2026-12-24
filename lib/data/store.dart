/// Everything the app remembers: printers, last used settings and past prints. It all stays in
/// one folder on the phone.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../engine/document.dart';
import '../engine/job.dart';
import '../engine/layout.dart';
import '../engine/printer.dart';

class HistoryEntry {
  HistoryEntry({
    required this.id,
    required this.time,
    required this.title,
    required this.printer,
    required this.files,
    required this.pages,
    required this.settings,
    required this.outcome,
    this.message,
  });

  final String id;
  final DateTime time;
  final String title;
  final String printer;
  final List<SourceFile> files;
  final List<(int, PageEdit)> pages;
  final PrintSettings settings;
  final JobOutcome outcome;
  final String? message;

  bool get isPhotos => files.every((f) => f.kind == SourceKind.image);

  Map<String, Object?> toJson() => {
    'id': id,
    'time': time.toIso8601String(),
    'title': title,
    'printer': printer,
    // Only the file name: the app's folder moves when iOS updates the app.
    'files': [
      for (final f in files) {...f.toJson(), 'path': p.basename(f.path)},
    ],
    'pages': [
      for (final (i, e) in pages) {'index': i, 'edit': e.toJson()},
    ],
    'settings': settings.toJson(),
    'outcome': outcome.name,
    'message': message,
  };

  factory HistoryEntry.fromJson(Map<String, Object?> j, String folder) {
    final id = j['id'] as String;
    return HistoryEntry(
      id: id,
      time: DateTime.parse(j['time'] as String),
      title: j['title'] as String,
      printer: j['printer'] as String,
      files: [
        for (final f in (j['files'] as List).cast<Map<String, Object?>>())
          SourceFile.fromJson({...f, 'path': p.join(folder, id, p.basename('${f['path']}'))}),
      ],
      pages: [
        for (final e in (j['pages'] as List).cast<Map<String, Object?>>())
          ((e['index'] as num).toInt(), PageEdit.fromJson(e['edit'] as Map<String, Object?>)),
      ],
      settings: PrintSettings.fromJson(j['settings'] as Map<String, Object?>),
      outcome: JobOutcome.values.byName(j['outcome'] as String),
      message: j['message'] as String?,
    );
  }
}

class Store extends ChangeNotifier {
  Store._(this.root);
  final Directory root;

  /// Old prints are dropped after this many, so the copies do not fill the phone.
  static const keep = 60;

  List<PrinterRef> printers = [];
  PrinterRef? printer;
  PrintSettings settings = const PrintSettings();
  List<HistoryEntry> history = [];

  /// The Wi-Fi each printer is on, by printer id, as the person wrote it. Phones only tell an app
  /// the name of the Wi-Fi in exchange for the exact location, which is too much to ask for this.
  Map<String, String> wifis = {};
  String? get wifi => wifis[printer?.id];

  /// A language chosen in the app, such as "ro", or null to follow the phone.
  String? language;

  File get _file => File(p.join(root.path, 'just_print.json'));
  String get _prints => p.join(root.path, 'prints');

  static Future<Store> load(Directory root) async {
    final s = Store._(root);
    await root.create(recursive: true);
    try {
      final j = jsonDecode(await s._file.readAsString()) as Map<String, Object?>;
      s.printers = (j['printers'] as List? ?? []).map(PrinterRef.fromJson).nonNulls.toList();
      s.printer = s.printers.where((e) => e.id == j['printer']).firstOrNull;
      if (j['wifis'] case final Map<String, Object?> m) {
        s.wifis = {for (final MapEntry(:key, :value) in m.entries) key: '$value'};
      }
      if (j['language'] case final String code) s.language = code;
      if (j['settings'] case final Map<String, Object?> m) s.settings = PrintSettings.fromJson(m);
      for (final e in j['history'] as List? ?? []) {
        try {
          s.history.add(HistoryEntry.fromJson(e as Map<String, Object?>, s._prints));
        } catch (_) {} // One unreadable entry should not lose the others.
      }
      await s._sweep({for (final e in j['history'] as List? ?? []) (e as Map)['id']});
    } catch (_) {} // First start, or a damaged file: begin empty.
    return s;
  }

  Future<void>? _writing;
  bool _again = false;

  /// Writes to a second file first, so a crash half way cannot damage the old one.
  Future<void> _save() async {
    notifyListeners();
    if (_writing != null) {
      _again = true;
      return _writing;
    }
    return _writing = () async {
      try {
        do {
          _again = false;
          final temp = File('${_file.path}.new');
          await temp.writeAsString(
            jsonEncode({
              'printers': [for (final e in printers) e.toJson()],
              'printer': printer?.id,
              'wifis': wifis,
              'settings': settings.toJson(),
              'language': language,
              'history': [for (final e in history) e.toJson()],
            }),
            flush: true,
          );
          await temp.rename(_file.path);
        } while (_again);
      } finally {
        _writing = null; // Also after a full phone, or nothing would be remembered until the next start.
      }
    }();
  }

  Future<void> choosePrinter(PrinterRef ref) {
    printers = [ref, ...printers.where((e) => e.id != ref.id)];
    printer = ref;
    return _save();
  }

  Future<void> forgetPrinter(PrinterRef ref) {
    printers = [...printers.where((e) => e.id != ref.id)];
    if (printer?.id == ref.id) printer = printers.firstOrNull;
    wifis = {...wifis}..remove(ref.id);
    return _save();
  }

  /// An empty [name] forgets it.
  Future<void> nameWifi(PrinterRef ref, String name) {
    final text = name.trim();
    wifis = {...wifis}..remove(ref.id);
    if (text.isNotEmpty) wifis[ref.id] = text;
    return _save();
  }

  Future<void> chooseLanguage(String? code) {
    language = code;
    return _save();
  }

  Future<void> rememberSettings(PrintSettings s) {
    // Copies are a one-off choice. Starting at 1 avoids an unpleasant surprise.
    settings = s.copyWith(copies: 1);
    return _save();
  }

  /// Keeps copies of the printed files, so that a print can be repeated after the original is gone.
  Future<void> addPrint(HistoryEntry e) async {
    final dir = Directory(p.join(_prints, e.id));
    final kept = <SourceFile>[];
    try {
      await dir.create(recursive: true);
      for (final (i, f) in e.files.indexed) {
        final to = p.join(dir.path, '$i${p.extension(f.name)}');
        await File(f.path).copy(to);
        kept.add(SourceFile(path: to, name: f.name, kind: f.kind));
      }
    } on FileSystemException {
      kept
        ..clear()
        ..addAll(e.files);
    }
    history = [
      HistoryEntry(
        id: e.id,
        time: e.time,
        title: e.title,
        printer: e.printer,
        files: kept,
        pages: e.pages,
        settings: e.settings,
        outcome: e.outcome,
        message: e.message,
      ),
      ...history,
    ];
    for (final old in history.skip(keep).toList()) {
      await _deleteFiles(old);
    }
    history = history.take(keep).toList();
    await _save();
  }

  /// Takes a print off the list but keeps its files, so that [restorePrint] can bring it back.
  /// [forgetPrint] ends that. If the app closes before, the next start does it.
  Future<void> removePrint(HistoryEntry e) {
    history = [...history.where((h) => h.id != e.id)];
    return _save();
  }

  Future<void> restorePrint(HistoryEntry e) {
    if (history.any((h) => h.id == e.id)) return Future.value();
    final older = history.indexWhere((h) => h.time.isBefore(e.time));
    history = [...history]..insert(older < 0 ? history.length : older, e);
    return _save();
  }

  /// Deletes the files of a removed print, unless it is back on the list.
  Future<void> forgetPrint(HistoryEntry e) async {
    if (!history.any((h) => h.id == e.id)) await _deleteFiles(e);
  }

  /// Deletes files left by prints that were removed just before the app closed.
  Future<void> _sweep(Set<Object?> listed) async {
    try {
      await for (final d in Directory(_prints).list()) {
        if (!listed.contains(p.basename(d.path))) await d.delete(recursive: true);
      }
    } on FileSystemException catch (_) {} // No prints yet. Otherwise the next start tries again.
  }

  Future<void> clearHistory() async {
    history = [];
    final dir = Directory(_prints);
    if (await dir.exists()) await dir.delete(recursive: true);
    await _save();
  }

  Future<void> _deleteFiles(HistoryEntry e) async {
    final dir = Directory(p.join(_prints, e.id));
    if (await dir.exists()) await dir.delete(recursive: true);
  }
}
