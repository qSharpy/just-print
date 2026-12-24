import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../engine/discovery.dart';
import '../engine/ipp.dart';
import '../engine/printer.dart';
import '../l10n/l10n.dart';
import 'app.dart';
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

class _PrintersState extends State<_Printers> {
  final _finder = PrinterFinder();
  StreamSubscription<Object?>? _sub;
  double? _scan;
  bool _scanned = false;
  String? _busy;
  String? _error;

  @override
  void initState() {
    super.initState();
    _sub = _finder.changes.listen((found) {
      if (!mounted) return;
      final store = AppScope.read(context).store;
      // A known printer that moved to a new address is followed without asking.
      for (final f in found) {
        if (store.printer?.id == f.id && store.printer?.uri != f.uri) unawaited(store.choosePrinter(f));
      }
      setState(() {});
    });
    unawaited(_finder.start());
    // Many routers block the usual search, so fall back to looking at each address.
    Future<void>.delayed(const Duration(seconds: 5), () {
      if (mounted && _finder.printers.isEmpty) unawaited(_scanNow());
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    unawaited(_finder.stop());
    super.dispose();
  }

  Future<void> _scanNow() async {
    if (_scan != null) return;
    setState(() => _scan = 0);
    try {
      await _finder.scan(onProgress: (v) => mounted ? setState(() => _scan = v) : null);
    } catch (_) {}
    if (mounted) {
      setState(() {
        _scan = null;
        _scanned = true;
      });
    }
  }

  Future<void> _choose(PrinterRef ref) async {
    if (_busy != null) return;
    setState(() {
      _busy = ref.id;
      _error = null;
    });
    final scope = AppScope.read(context);
    try {
      final caps = await fetchCaps(ref.uri).timeout(const Duration(seconds: 15));
      await scope.store.choosePrinter(ref);
      scope.printerStatus.know(caps);
      if (mounted) Navigator.of(context).pop();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = null;
        _error = context.l.printerDidNotAnswer(ref.name);
      });
    }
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
    final store = AppScope.of(context).store;
    final theme = Theme.of(context);
    final muted = TextStyle(fontSize: 15, height: 1.4, color: theme.colorScheme.onSurfaceVariant);
    final found = _finder.printers;
    final saved = store.printers.where((s) => !found.any((f) => f.id == s.id));
    Widget tile(PrinterRef ref, {bool canForget = false}) {
      final chosen = store.printer?.id == ref.id;
      return ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 24),
        leading: Icon(
          chosen ? Icons.check_circle : Icons.print_outlined,
          color: chosen ? theme.colorScheme.secondary : null,
        ),
        title: Text(ref.name, style: const TextStyle(fontWeight: FontWeight.w600)),
        subtitle: Text(
          [
                if (ref.model.isNotEmpty && ref.model != ref.name) ref.model,
                if (ref.location.isNotEmpty) ref.location,
                if (canForget) context.l.notSeen,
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
          if (found.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 8, 24, 8),
              child: Text(
                _scanned && _scan == null ? context.l.noPrinterFound : context.l.lookingForPrinters,
                style: muted,
              ),
            ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 8, 24, 8),
              child: Text(_error!, style: TextStyle(fontSize: 15, color: theme.colorScheme.error)),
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
          _ => '$e',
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
