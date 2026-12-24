import 'dart:convert';
import 'dart:io';

/// ippeveprinter, the reference IPP printer from CUPS, dressed up as one of the printers in tool/.
class Simulator {
  Simulator._(this.process, this.uri, this.spool);
  final Process process;
  final Uri uri;
  final Directory spool;

  static bool get isInstalled => Platform.isLinux && Process.runSync('which', ['ippeveprinter']).exitCode == 0;

  static Future<Simulator> start(String conf, Directory dir, {String name = 'Simulated'}) async {
    final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = socket.port;
    await socket.close();
    final spool = await Directory('${dir.path}/spool').create();
    final process = await Process.start('ippeveprinter', [
      '-r', 'off', '-n', 'localhost', '-p', '$port', '-d', spool.path, '-k', '-a', 'tool/$conf', name, //
    ]);
    process.stdout.drain<void>();
    process.stderr.drain<void>();
    for (var i = 0; i < 50; i++) {
      try {
        (await Socket.connect('localhost', port)).destroy();
        return Simulator._(process, Uri.parse('ipp://localhost:$port/ipp/print'), spool);
      } catch (_) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    }
    process.kill();
    throw StateError('ippeveprinter did not start');
  }

  File get job => spool
      .listSync(recursive: true)
      .whereType<File>()
      .singleWhere((f) => f.lengthSync() > 0 && RegExp(r'\.(urf|pwg|ras|prn|jpg|pdf|bin)$').hasMatch(f.path));

  /// Reads the job with libcups. Each page comes back with its header and a picture file.
  static List<Map<String, Object?>> decode(File job, String prefix) {
    final r = Process.runSync('python3', ['tool/decode_raster.py', job.path, prefix]);
    if (r.exitCode != 0) throw StateError('${r.stderr}');
    return LineSplitter.split(r.stdout as String).map((l) => (jsonDecode(l) as Map).cast<String, Object?>()).toList();
  }
}
