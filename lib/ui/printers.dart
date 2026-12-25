import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../engine/discovery.dart';
import '../engine/ipp.dart';
import '../engine/printer.dart';
import '../l10n/l10n.dart';
import 'app.dart';
import 'report.dart';
import 'theme.dart';

Future<void> showPrinters(BuildContext context) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (_) => const _Printers(),
);

class _Printers extends StatefulWidget {
  const _Printers();
  @override
  State<_Printers> createState() => _PrintersState();
}

class _PrintersState extends State<_Printers> with WidgetsBindingObserver {
  var _finder = PrinterFinder();
  StreamSubscription<Object?>? _sub;
  Timer? _scanSoon;
  Timer? _watch;
  String? _network;

  /// The person went to choose another Wi-Fi.
  bool _switching = false;
  double? _scan;
  bool _scanned = false;
  String? _busy;
  String? _error;

  /// The printer that was found but would not say what it can do, and why.
  (PrinterRef, String)? _refused;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _search();
    unawaited(_checkNetwork());
    _watch = Timer.periodic(const Duration(seconds: 2), (_) => _checkNetwork());
  }

  void _search() {
    final finder = _finder;
    _sub = finder.changes.listen((found) {
      if (!mounted) return;
      final scope = AppScope.read(context);
      final store = scope.store;
      for (final f in found) {
        if (store.printer?.id != f.id) continue;
        // A known printer that moved to a new address is followed without asking.
        if (store.printer?.uri != f.uri) {
          unawaited(store.choosePrinter(f));
        } else if (scope.printerStatus.reach == Reach.away) {
          unawaited(scope.printerStatus.refresh());
        }
      }
      setState(() {});
    });
    unawaited(finder.start());
    // Many routers block the usual search, so fall back to looking at each address.
    _scanSoon = Timer(const Duration(seconds: 5), () {
      if (finder.printers.isEmpty) unawaited(_scanNow());
    });
  }

  /// Starts over, as what was found on one Wi-Fi says nothing about the next.
  void _searchAgain() {
    _scanSoon?.cancel();
    _sub?.cancel();
    unawaited(_finder.stop());
    setState(() {
      _finder = PrinterFinder();
      _scan = null;
      _scanned = false;
      _error = null;
      _refused = null;
    });
    _search();
  }

  Future<void> _checkNetwork() async {
    String now;
    try {
      now = await ownAddresses();
    } catch (_) {
      return;
    }
    if (!mounted || now.isEmpty || now == _network) return;
    final first = _network == null;
    _network = now;
    if (!first) _searchAgain();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // On an iPhone the way to another Wi-Fi leads out of the app.
    if (state == AppLifecycleState.paused && AppScope.read(context).printerStatus.reach == Reach.away) {
      _switching = true;
    }
    if (state == AppLifecycleState.resumed && _finder.printers.isEmpty) _searchAgain();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scope = AppScope.of(context);
    final printer = scope.store.printer;
    if (!_switching || printer == null || scope.printerStatus.reach != Reach.ready) return;
    // The chosen printer answers on the new Wi-Fi, so there is nothing left to do here.
    _switching = false;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !(ModalRoute.of(context)?.isCurrent ?? false)) return;
      say(context, context.l.printerFound(printer.shortName));
      Navigator.of(context).pop();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _scanSoon?.cancel();
    _watch?.cancel();
    _sub?.cancel();
    unawaited(_finder.stop());
    super.dispose();
  }

  Future<void> _scanNow() async {
    if (_scan != null) return;
    final finder = _finder;
    bool current() => mounted && finder == _finder;
    setState(() => _scan = 0);
    try {
      await finder.scan(onProgress: (v) => current() ? setState(() => _scan = v) : null);
    } catch (_) {}
    if (current()) {
      setState(() {
        _scan = null;
        _scanned = true;
      });
    }
  }

  Future<void> _changeWifi() async {
    _switching = true;
    try {
      await const MethodChannel('just_print/wifi').invokeMethod<void>('choose');
    } catch (_) {
      if (mounted) setState(() => _error = context.l.wifiNotOpened);
    }
  }

  Future<void> _nameWifi(PrinterRef ref) async {
    final store = AppScope.read(context).store;
    final name = await showDialog<String>(
      context: context,
      builder: (_) => _WifiDialog(name: store.wifis[ref.id] ?? ''),
    );
    if (name != null) await store.nameWifi(ref, name);
  }

  Future<void> _choose(PrinterRef ref) async {
    if (_busy != null) return;
    setState(() {
      _busy = ref.id;
      _error = null;
      _refused = null;
    });
    final scope = AppScope.read(context);
    try {
      final caps = await fetchCaps(ref.uri).timeout(const Duration(seconds: 15));
      await scope.store.choosePrinter(ref);
      scope.printerStatus.know(caps);
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = null;
        // One that is only remembered may be off or elsewhere, which is not worth a report.
        if (_finder.printers.any((f) => f.id == ref.id)) _refused = (ref, '$e');
        _error = context.l.printerDidNotAnswer(ref.name);
      });
    }
  }

  void _report() {
    if (_refused case (final printer, final error)) {
      unawaited(showReport(context, printer, error: error));
      return;
    }
    final store = AppScope.read(context).store;
    final printer = store.printer!;
    final last = store.history.where((h) => h.printer == printer.shortName).firstOrNull;
    unawaited(showReport(context, printer, last: last, error: last?.message));
  }

  Future<void> _byAddress() async {
    final ref = await showDialog<(PrinterRef, PrinterCaps)>(context: context, builder: (_) => const _AddressDialog());
    if (ref == null || !mounted) return;
    final scope = AppScope.read(context);
    await scope.store.choosePrinter(ref.$1);
    scope.printerStatus.know(ref.$2);
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final store = scope.store;
    final reach = scope.printerStatus.reach;
    final theme = Theme.of(context);
    final muted = TextStyle(fontSize: 15, height: 1.4, color: theme.colorScheme.onSurfaceVariant);
    final found = _finder.printers;
    final saved = store.printers.where((s) => !found.any((f) => f.id == s.id));
    final printer = store.printer;
    final away = printer != null && reach == Reach.away && !found.any((f) => f.id == printer.id);
    final wifi = store.wifi;
    Widget tile(PrinterRef ref, {bool canForget = false}) {
      final chosen = store.printer?.id == ref.id;
      return ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 24),
        selected: chosen,
        selectedColor: theme.colorScheme.onSurface,
        leading: Icon(
          chosen ? Icons.check_circle : Icons.print_outlined,
          color: chosen ? theme.colorScheme.secondary : null,
        ),
        title: Text(ref.name, style: const TextStyle(fontWeight: FontWeight.w600)),
        subtitle: Text(
          [
                if (ref.model.isNotEmpty && ref.model != ref.name) ref.model,
                if (ref.location.isNotEmpty) ref.location,
                if (canForget && !(chosen && reach == Reach.ready)) context.l.notSeen,
              ].firstOrNull ??
              ref.uri.host,
          style: muted.copyWith(fontSize: 14),
        ),
        trailing: _busy == ref.id
            ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2))
            : canForget
            ? IconButton(
                tooltip: context.l.forgetPrinter(ref.name),
                icon: const Icon(Icons.close),
                onPressed: () => store.forgetPrinter(ref),
              )
            : null,
        onTap: () => _choose(ref),
      );
    }

    return SingleChildScrollView(
      padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom + 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
            child: Row(
              children: [
                Expanded(child: Text(context.l.printers, style: theme.textTheme.titleLarge)),
                if (_scan != null || !_scanned && found.isEmpty)
                  SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2.5, value: _scan)),
              ],
            ),
          ),
          for (final p in found) tile(p),
          for (final p in saved) tile(p, canForget: true),
          if (printer != null && !away && (wifi != null || reach == Reach.ready))
            Align(
              alignment: Alignment.centerLeft,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: TextButton.icon(
                  key: const Key('wifi-name'),
                  onPressed: () => _nameWifi(printer),
                  icon: const Icon(Icons.wifi, size: 20),
                  label: Text(wifi == null ? context.l.addWifiName : context.l.onWifi(wifi)),
                ),
              ),
            ),
          if (found.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 8, 24, 8),
              child: Text(
                _scanned && _scan == null ? context.l.noPrinterFound : context.l.lookingForPrinters,
                style: muted,
              ),
            ),
          if (away || found.isEmpty && _scanned && _scan == null)
            _OtherWifi(
              wifi: away ? wifi : null,
              onChange: Theme.of(context).platform == TargetPlatform.android ? _changeWifi : null,
              onName: away && wifi != null ? () => _nameWifi(printer) : null,
            ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 8, 24, 8),
              child: Text(_error!, style: TextStyle(fontSize: 15, color: theme.colorScheme.error)),
            ),
          if (_refused != null || printer != null && reach == Reach.ready)
            Align(
              alignment: Alignment.centerLeft,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: TextButton.icon(
                  key: const Key('report-printer'),
                  onPressed: _report,
                  icon: const Icon(Icons.outgoing_mail, size: 20),
                  label: Text(context.l.sendPrinterReport),
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
            child: Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: _scan == null ? _scanNow : null,
                    child: ShrinkLabel(context.l.searchDeeper),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: OutlinedButton(
                    key: const Key('address'),
                    onPressed: _byAddress,
                    child: ShrinkLabel(context.l.enterAddress),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// What to do when the printer may be on another Wi-Fi. No app may change the Wi-Fi by itself, but
/// Android can show its list of them on top of the app.
class _OtherWifi extends StatelessWidget {
  const _OtherWifi({required this.wifi, required this.onChange, required this.onName});

  /// The Wi-Fi the printer is on, if the person wrote it down.
  final String? wifi;

  /// Null where the app cannot open the list, as on an iPhone.
  final VoidCallback? onChange;
  final VoidCallback? onName;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final l = context.l;
    final text = switch ((wifi, onChange)) {
      (final name?, null) => l.otherWifiNamedIphone(name),
      (final name?, _) => l.otherWifiNamed(name),
      (null, null) => l.otherWifiIphone,
      (null, _) => l.otherWifi,
    };
    return Container(
      key: const Key('other-wifi'),
      margin: const EdgeInsets.fromLTRB(20, 10, 20, 4),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(color: scheme.secondaryContainer, borderRadius: BorderRadius.circular(18)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            l.otherWifiTitle,
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: scheme.onSecondaryContainer),
          ),
          const SizedBox(height: 6),
          Text(text, style: TextStyle(fontSize: 15, height: 1.4, color: scheme.onSecondaryContainer)),
          if (onChange != null) ...[
            const SizedBox(height: 14),
            FilledButton.icon(
              key: const Key('change-wifi'),
              onPressed: onChange,
              icon: const Icon(Icons.wifi),
              label: ShrinkLabel(l.changeWifi),
            ),
          ],
          if (onName != null)
            TextButton(
              key: const Key('wifi-name'),
              style: TextButton.styleFrom(foregroundColor: scheme.onSecondaryContainer),
              onPressed: onName,
              child: Text(l.correctWifiName),
            ),
        ],
      ),
    );
  }
}

class _WifiDialog extends StatefulWidget {
  const _WifiDialog({required this.name});
  final String name;
  @override
  State<_WifiDialog> createState() => _WifiDialogState();
}

class _WifiDialogState extends State<_WifiDialog> {
  late final _text = TextEditingController(text: widget.name);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _save() => Navigator.of(context).pop(_text.text);

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(context.l.wifiName),
    content: TextField(
      key: const Key('wifi-text'),
      controller: _text,
      autofocus: true,
      autocorrect: false,
      onSubmitted: (_) => _save(),
      decoration: InputDecoration(helperText: context.l.wifiNameHelp, helperMaxLines: 6),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(context.l.cancel)),
      TextButton(key: const Key('wifi-save'), onPressed: _save, child: Text(context.l.save)),
    ],
  );
}

class _AddressDialog extends StatefulWidget {
  const _AddressDialog();
  @override
  State<_AddressDialog> createState() => _AddressDialogState();
}

class _AddressDialogState extends State<_AddressDialog> {
  final _text = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _connect() async {
    if (_busy || _text.text.trim().isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final (uri, caps) = await probeAddress(_text.text);
      if (mounted) Navigator.of(context).pop((refFromCaps(uri, caps), caps));
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = switch (e) {
          SocketException() || TimeoutException() => context.l.nothingAnswered,
          IppException(:final message) => message(context.l),
          _ => context.l.errorNoService, // Something is there, but it does not talk like a printer.
        };
      });
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(context.l.printerAddress),
    content: TextField(
      controller: _text,
      autofocus: true,
      autocorrect: false,
      keyboardType: TextInputType.url,
      onSubmitted: (_) => _connect(),
      decoration: InputDecoration(
        hintText: '192.168.1.50',
        helperText: context.l.addressHelp,
        helperMaxLines: 2,
        errorText: _error,
        errorMaxLines: 3,
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(context.l.cancel)),
      TextButton(onPressed: _busy ? null : _connect, child: Text(_busy ? context.l.connecting : context.l.connect)),
    ],
  );
}
