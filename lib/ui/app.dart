import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../data/store.dart';
import '../engine/document.dart';
import '../engine/printer.dart';
import 'home.dart';
import 'preview.dart';
import 'theme.dart';

/// The parts every screen needs. [caps] holds what the chosen printer last said about itself.
class AppScope extends InheritedNotifier<Listenable> {
  AppScope({super.key, required this.store, required this.printerStatus, required this.temp, required super.child})
    : super(notifier: Listenable.merge([store, printerStatus]));

  final Store store;
  final PrinterStatus printerStatus;
  final Directory temp;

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

  void _onStore() {
    final now = store.printer;
    if (now?.id == _for?.id && now?.uri == _for?.uri) return;
    if (now?.id != _for?.id) caps = null;
    _for = now;
    unawaited(refresh());
  }

  Future<void> refresh() async {
    final printer = store.printer;
    final turn = ++_turn;
    if (printer == null) {
      reach = Reach.none;
      notifyListeners();
      return;
    }
    if (reach != Reach.ready) reach = Reach.asking;
    notifyListeners();
    PrinterCaps? answer;
    try {
      answer = await fetchCaps(printer.uri).timeout(const Duration(seconds: 15));
    } catch (_) {}
    if (turn != _turn) return;
    if (answer != null) caps = answer;
    reach = answer == null ? Reach.away : Reach.ready;
    notifyListeners();
  }

  /// Puts in an answer that was just fetched elsewhere.
  void know(PrinterCaps value) {
    _turn++;
    _for = store.printer;
    caps = value;
    reach = Reach.ready;
    notifyListeners();
  }

  @override
  void dispose() {
    store.removeListener(_onStore);
    super.dispose();
  }
}

class JustPrintApp extends StatefulWidget {
  const JustPrintApp({super.key, required this.store, required this.temp});
  final Store store;
  final Directory temp;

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
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_status.refresh());
  }

  Future<void> _onIncoming(MethodCall call) async {
    final context = _navigator.currentContext;
    if (context == null || !context.mounted) return;
    if (call.method == 'failed') {
      say(context, 'That file could not be read.');
      return;
    }
    final files = <SourceFile>[
      for (final f in (call.arguments as List).cast<Map<Object?, Object?>>())
        await SourceFile.detect('${f['path']}', name: '${f['name']}'),
    ];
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
    child: MaterialApp(
      title: 'Just Print',
      navigatorKey: _navigator,
      debugShowCheckedModeBanner: false,
      theme: appTheme(Brightness.light),
      darkTheme: appTheme(Brightness.dark),
      home: const HomeScreen(),
    ),
  );
}

void say(BuildContext context, String message) => ScaffoldMessenger.of(context)
  ..hideCurrentSnackBar()
  ..showSnackBar(SnackBar(content: Text(message)));
