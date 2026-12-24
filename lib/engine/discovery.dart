/// Finds printers: by asking the network who prints (Bonjour), and by knocking on doors when
/// the router keeps those questions from getting through.
library;

import 'dart:async';
import 'dart:io';

import 'package:bonsoir/bonsoir.dart';

import 'printer.dart';

class PrinterFinder {
  final _found = <String, PrinterRef>{};
  final _changes = StreamController<List<PrinterRef>>.broadcast();
  final _running = <(BonsoirDiscovery, StreamSubscription<Object?>)>[];
  bool _stopped = false;

  Stream<List<PrinterRef>> get changes => _changes.stream;
  List<PrinterRef> get printers =>
      _found.values.toList()..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

  Future<void> start() async {
    for (final type in const ['_ipp._tcp', '_ipps._tcp']) {
      try {
        final search = BonsoirDiscovery(type: type, printLogs: false);
        await search.initialize();
        final sub = search.eventStream!.listen((event) {
          switch (event) {
            case BonsoirDiscoveryServiceFoundEvent(:final service):
              unawaited(service.resolve(search.serviceResolver).catchError((_) {}));
            case BonsoirDiscoveryServiceResolvedEvent(:final service) ||
                BonsoirDiscoveryServiceUpdatedEvent(:final service):
              final ref = refFromService(service);
              if (ref != null) _add(ref);
            default:
          }
        }, onError: (_) {});
        _running.add((search, sub));
        await search.start();
        if (_stopped) await stop();
      } catch (_) {
        // No Bonjour on this device or network. The address scan still works.
      }
    }
  }

  void _add(PrinterRef ref) {
    if (_stopped) return;
    // One printer often announces itself twice, plain and secure. Keep the plain address, as
    // small printers are slow at encryption, and the same printer at the same host only once.
    for (final MapEntry(:key, value: old) in _found.entries.toList()) {
      if (old.id == ref.id || old.uri.host == ref.uri.host && old.uri.port == ref.uri.port) {
        if (old.uri.scheme == 'ipp' && ref.uri.scheme == 'ipps') return;
        _found.remove(key);
      }
    }
    _found[ref.id] = ref;
    _changes.add(printers);
  }

  /// Knocks on port 631 at every address of the phone's own network.
  Future<int> scan({void Function(double)? onProgress}) async {
    final interfaces = await NetworkInterface.list(type: InternetAddressType.IPv4);
    final own = {
      for (final i in interfaces)
        for (final a in i.addresses)
          if (isPrivate(a.rawAddress)) a.address,
    };
    final targets = [
      for (final net in {for (final a in own) a.substring(0, a.lastIndexOf('.'))})
        for (var h = 1; h < 255; h++)
          if (!own.contains('$net.$h')) '$net.$h',
    ];
    var next = 0, done = 0, hits = 0;
    Future<void> walk() async {
      while (next < targets.length && !_stopped) {
        final host = targets[next++];
        try {
          (await Socket.connect(host, 631, timeout: const Duration(milliseconds: 900))).destroy();
          final (uri, caps) = await probeAddress(host);
          hits++;
          _add(refFromCaps(uri, caps));
        } catch (_) {}
        onProgress?.call(++done / targets.length);
      }
    }

    await Future.wait([for (var i = 0; i < 40; i++) walk()]);
    return hits;
  }

  Future<void> stop() async {
    _stopped = true;
    final all = [..._running];
    _running.clear();
    for (final (search, sub) in all) {
      await sub.cancel();
      await search.stop().catchError((_) {});
    }
    if (!_changes.isClosed) await _changes.close();
  }
}

/// The phone's own addresses. They change when it moves to another Wi-Fi, and unlike the name of
/// the Wi-Fi they need no permission. Empty without a network.
Future<String> ownAddresses() async {
  final interfaces = await NetworkInterface.list(type: InternetAddressType.IPv4);
  return ([for (final i in interfaces) ...i.addresses.map((a) => a.address)]..sort()).join(' ');
}

bool isPrivate(List<int> ip) =>
    ip[0] == 10 || (ip[0] == 172 && ip[1] >= 16 && ip[1] < 32) || (ip[0] == 192 && ip[1] == 168);

String _cleanId(String uuid) => uuid.toLowerCase().replaceFirst('urn:uuid:', '');

PrinterRef refFromCaps(Uri uri, PrinterCaps caps) {
  final name = caps.name.isNotEmpty ? caps.name : caps.model;
  return PrinterRef(
    id: caps.uuid.isNotEmpty ? _cleanId(caps.uuid) : '${uri.host}:${uri.port}',
    name: name.isEmpty ? uri.host : name,
    uri: uri,
    model: caps.model,
  );
}

PrinterRef? refFromService(BonsoirService s) {
  final txt = {for (final e in s.attributes.entries) e.key.toLowerCase(): e.value};
  // Prefer a plain IPv4 address: names ending in .local do not resolve on every Android phone.
  final host =
      s.hostAddresses.where((a) => InternetAddress.tryParse(a)?.type == InternetAddressType.IPv4).firstOrNull ??
      s.hostAddresses.where((a) => !a.toLowerCase().startsWith('fe80')).firstOrNull ??
      s.hostname;
  if (host == null || host.isEmpty || s.port == 0) return null;
  var path = txt['rp'] ?? 'ipp/print';
  while (path.startsWith('/')) {
    path = path.substring(1);
  }
  final model = txt['ty'] ?? '';
  return PrinterRef(
    id: txt['uuid']?.isNotEmpty ?? false ? _cleanId(txt['uuid']!) : s.name,
    name: s.name.isEmpty ? model : s.name,
    uri: Uri(scheme: s.type.contains('ipps') ? 'ipps' : 'ipp', host: host, port: s.port, path: '/$path'),
    model: model,
    location: txt['note'] ?? '',
  );
}
