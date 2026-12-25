import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../data/store.dart';
import '../data/updates.dart';
import '../engine/document.dart';
import '../engine/printer.dart';
import '../l10n/l10n.dart';
import 'home.dart';
import 'preview.dart';
import 'theme.dart';

/// The parts every screen needs. [caps] holds what the chosen printer last said about itself.
class AppScope extends InheritedNotifier<Listenable> {
  AppScope({
    super.key,
    required this.store,
    required this.printerStatus,
    required this.temp,
    this.updates,
    this.version,
    required super.child,
  }) : super(notifier: Listenable.merge([store, printerStatus, updates]));

  final Store store;
  final PrinterStatus printerStatus;
  final Directory temp;

  /// Null where the app cannot update itself, as on an iPhone.
  final Updates? updates;

  /// The app's own version, null if the phone did not say.
  final String? version;

  static AppScope of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<AppScope>()!;
  static AppScope read(BuildContext context) => context.getInheritedWidgetOfExactType<AppScope>()!;
}

enum Reach { none, asking, ready, away }

/// Keeps an eye on the chosen printer.
class PrinterStatus extends ChangeNotifier {
  PrinterStatus(this.store) {
    store.addListener(_onStore);
    _onStore();
  }

  final Store store;
  Reach reach = Reach.none;
  PrinterCaps? caps;
  PrinterRef? _for;
  int _turn = 0;
  Timer? _next;
  bool _watching = true;

  void _onStore() {
    final now = store.printer;
    if (now?.id == _for?.id && now?.uri == _for?.uri) return;
    if (now?.id != _for?.id) caps = null;
    _for = now;
    unawaited(refresh());
  }

  /// A [quiet] try does not show that it is asking.
  Future<void> refresh({bool quiet = false}) async {
    final printer = store.printer;
    final turn = ++_turn;
    _next?.cancel();
    if (printer == null) {
      reach = Reach.none;
      notifyListeners();
      return;
    }
    if (!quiet) {
      if (reach != Reach.ready) reach = Reach.asking;
      notifyListeners();
    }
    PrinterCaps? answer;
    try {
      answer = await fetchCaps(printer.uri).timeout(const Duration(seconds: 15));
    } catch (_) {}
    if (turn != _turn) return;
    if (answer != null) caps = answer;
    reach = answer == null ? Reach.away : Reach.ready;
    notifyListeners();
    _askAgain();
  }

  /// Many printers still say "printing" for a moment after the last page is out. A printer that is
  /// away may be switched on, or the phone may move to its Wi-Fi.
  void _askAgain() {
    _next?.cancel();
    if (!_watching) return;
    if (reach == Reach.away) {
      _next = Timer(const Duration(seconds: 4), () => refresh(quiet: true));
    } else if (caps?.state == 4) {
      _next = Timer(const Duration(seconds: 3), refresh);
    }
  }

  /// No questions to the printer while the app is out of sight.
  void watch(bool visible) {
    _watching = visible;
    visible ? unawaited(refresh()) : _next?.cancel();
  }

  /// Puts in an answer that was just fetched elsewhere.
  void know(PrinterCaps value) {
    _turn++;
    _for = store.printer;
    caps = value;
    reach = Reach.ready;
    notifyListeners();
    _askAgain();
  }

  @override
  void dispose() {
    _turn++;
    _next?.cancel();
    store.removeListener(_onStore);
    super.dispose();
  }
}

class JustPrintApp extends StatefulWidget {
  const JustPrintApp({super.key, required this.store, required this.temp, this.updates, this.version});
  final Store store;
  final Directory temp;
  final Updates? updates;
  final String? version;

  @override
  State<JustPrintApp> createState() => _JustPrintAppState();
}

class _JustPrintAppState extends State<JustPrintApp> with WidgetsBindingObserver {
  static const _incoming = MethodChannel('just_print/incoming');
  final _navigator = GlobalKey<NavigatorState>();
  late final _status = PrinterStatus(widget.store);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _incoming.setMethodCallHandler(_onIncoming);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // Tells the phone side that files shared to the app can be handed over now.
      _incoming.invokeMethod<void>('ready').catchError((_) {});
      unawaited(widget.updates?.check());
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _status.watch(true);
      unawaited(widget.updates?.check());
    }
    if (state == AppLifecycleState.paused) _status.watch(false);
  }

  Future<void> _onIncoming(MethodCall call) async {
    final context = _navigator.currentContext;
    if (context == null || !context.mounted) return;
    final unnamed = context.l.sharedFile;
    if (call.method == 'failed') {
      say(context, context.l.fileNotRead);
      return;
    }
    final files = <SourceFile>[];
    try {
      for (final f in (call.arguments as List).cast<Map<Object?, Object?>>()) {
        files.add(await SourceFile.detect('${f['path']}', name: '${f['name'] ?? unnamed}'));
      }
    } on FileSystemException {
      if (context.mounted) say(context, context.l.fileNotRead);
      return;
    }
    if (files.isEmpty || !context.mounted) return;
    await openForPrinting(context, files);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _status.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AppScope(
    store: widget.store,
    printerStatus: _status,
    temp: widget.temp,
    updates: widget.updates,
    version: widget.version,
    child: ListenableBuilder(
      listenable: widget.store,
      builder: (_, _) => MaterialApp(
        title: 'Just Print',
        navigatorKey: _navigator,
        debugShowCheckedModeBanner: false,
        locale: switch (widget.store.language) {
          final code? => Locale(code),
          null => null,
        },
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: appTheme(Brightness.light),
        darkTheme: appTheme(Brightness.dark),
        home: const HomeScreen(),
      ),
    ),
  );
}

void say(BuildContext context, String message) => ScaffoldMessenger.of(context)
  ..hideCurrentSnackBar()
  ..showSnackBar(SnackBar(content: Text(message)));
