import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:just_print/data/store.dart';
import 'package:just_print/engine/printer.dart';
import 'package:just_print/ui/app.dart';

void main() {
  test('the printer is asked again until it is no longer printing', () async {
    // The real Xerox still said "printing" for two seconds after the job was done.
    final states = [4, 4, 3];
    var asked = 0;
    final server = await HttpServer.bind('127.0.0.1', 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      await request.drain<void>();
      final state = states[asked < states.length ? asked : states.length - 1];
      asked++;
      const name = 'printer-state';
      request.response.add([
        ...[1, 1, 0, 0, 0, 0, 0, 1, 4, 0x23, 0, name.length, ...name.codeUnits],
        ...[0, 4, 0, 0, 0, state, 3],
      ]);
      await request.response.close();
    });

    final dir = await Directory.systemTemp.createTemp('just_print');
    addTearDown(() => dir.delete(recursive: true));
    final store = await Store.load(dir);
    await store.choosePrinter(
      PrinterRef(id: 'x', name: 'Xerox', uri: Uri.parse('ipp://127.0.0.1:${server.port}/ipp/print')),
    );
    final status = PrinterStatus(store);
    addTearDown(status.dispose);

    final seen = <int>[];
    final idle = Completer<void>();
    status.addListener(() {
      if (status.caps case final caps? when status.reach == Reach.ready) {
        if (seen.isEmpty || seen.last != caps.state) seen.add(caps.state);
        if (caps.state == 3 && !idle.isCompleted) idle.complete();
      }
    });
    await idle.future.timeout(const Duration(seconds: 15));
    expect(seen, [4, 3]);

    // An idle printer is left alone.
    await Future<void>.delayed(const Duration(seconds: 4));
    expect(asked, 3);
  });
}
