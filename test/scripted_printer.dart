import 'dart:io';

import 'package:just_print/engine/ipp.dart';

/// A printer that says exactly what a test tells it to say, so that every moment of a print can be
/// looked at.
class ScriptedPrinter {
  ScriptedPrinter._(this._server);
  final HttpServer _server;

  /// 3 pending, 5 processing, 9 completed. Null once the printer has forgotten the job.
  int? jobState = 5;
  List<String> jobReasons = const ['none'];
  int? pagesDone = 0;
  List<String> printerReasons = const ['none'];

  Uri get uri => Uri.parse('ipp://127.0.0.1:${_server.port}/ipp/print');

  static Future<ScriptedPrinter> start() async {
    final printer = ScriptedPrinter._(await HttpServer.bind('127.0.0.1', 0));
    printer._server.listen(printer._answer);
    return printer;
  }

  Future<void> stop() => _server.close(force: true);

  Future<void> _answer(HttpRequest request) async {
    final head = <int>[];
    await for (final chunk in request) {
      if (head.length < 4) head.addAll(chunk);
    }
    final operation = head[2] << 8 | head[3];
    final forgotten = operation == IppOp.getJobAttributes && jobState == null;
    // An answer is built like a request, with the status in the place of the operation.
    final answer = IppRequest(forgotten ? 0x0406 : 0, uri);
    switch (operation) {
      case IppOp.printJob:
        answer
          ..group(IppTag.job)
          ..integer('job-id', 1);
      case IppOp.getJobAttributes when !forgotten:
        answer
          ..group(IppTag.job)
          ..integer('job-state', jobState!, tag: IppTag.enumeration)
          ..strings(IppTag.keyword, 'job-state-reasons', jobReasons);
        if (pagesDone case final n?) answer.integer('job-impressions-completed', n);
      case IppOp.getPrinterAttributes:
        answer
          ..group(IppTag.printer)
          ..string(IppTag.name, 'printer-info', 'Scripted')
          ..integer('printer-state', 4, tag: IppTag.enumeration)
          ..strings(IppTag.keyword, 'printer-state-reasons', printerReasons)
          ..string(IppTag.mimeType, 'document-format-supported', 'image/urf')
          ..strings(IppTag.keyword, 'urf-supported', const ['W8', 'RS300'])
          ..string(IppTag.keyword, 'media-ready', 'iso_a4_210x297mm');
    }
    request.response.add(answer.finish());
    await request.response.close();
  }
}
