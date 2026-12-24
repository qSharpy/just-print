/// A small IPP client: just enough of RFC 8010 and RFC 8011 to ask a printer what it accepts,
/// send it a job and follow that job.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

abstract final class IppTag {
  static const operation = 0x01;
  static const job = 0x02;
  static const end = 0x03;
  static const printer = 0x04;
  static const integer = 0x21;
  static const boolean = 0x22;
  static const enumeration = 0x23;
  static const octets = 0x30;
  static const resolution = 0x32;
  static const range = 0x33;
  static const beginCollection = 0x34;
  static const endCollection = 0x37;
  static const keyword = 0x44;
  static const name = 0x42;
  static const uri = 0x45;
  static const charset = 0x47;
  static const language = 0x48;
  static const mimeType = 0x49;
  static const memberName = 0x4a;
}

abstract final class IppOp {
  static const printJob = 0x0002;
  static const cancelJob = 0x0008;
  static const getJobAttributes = 0x0009;
  static const getPrinterAttributes = 0x000b;
}

class IppRange {
  const IppRange(this.low, this.high);
  final int low, high;
}

class IppResolution {
  const IppResolution(this.x, this.y);
  final int x, y;
}

typedef IppAttributes = Map<String, List<Object?>>;

class IppException implements Exception {
  IppException(this.message);
  final String message;
  @override
  String toString() => message;
}

class IppResponse {
  IppResponse(this.status, this.groups);
  final int status;
  final List<(int tag, IppAttributes)> groups;

  bool get ok => status < 0x0100;
  IppAttributes group(int tag) => {
    for (final (t, attributes) in groups)
      if (t == tag) ...attributes,
  };
  String? get statusMessage => group(IppTag.operation).text('status-message');
}

extension IppRead on IppAttributes {
  String? text(String name) => this[name]?.whereType<String>().firstOrNull;
  List<String> texts(String name) => this[name]?.whereType<String>().toList() ?? const [];
  int? number(String name) => this[name]?.whereType<int>().firstOrNull;
  List<int> numbers(String name) => this[name]?.whereType<int>().toList() ?? const [];
  bool? flag(String name) => this[name]?.whereType<bool>().firstOrNull;
}

class IppRequest {
  IppRequest(int operation, Uri printer, {(int, int) version = (2, 0)}) {
    _b.add([version.$1, version.$2]);
    _u16(operation);
    _u32(++_requestId);
    _b.addByte(IppTag.operation);
    string(IppTag.charset, 'attributes-charset', 'utf-8');
    string(IppTag.language, 'attributes-natural-language', 'en');
    string(IppTag.uri, 'printer-uri', printer.toString());
  }

  static int _requestId = 0;
  final _b = BytesBuilder(copy: false);

  void _u16(int v) => _b.add([v >> 8 & 255, v & 255]);
  void _u32(int v) => _b.add([v >> 24 & 255, v >> 16 & 255, v >> 8 & 255, v & 255]);

  void group(int tag) => _b.addByte(tag);

  void _attribute(int tag, String name, List<int> value) {
    final n = utf8.encode(name);
    _b.addByte(tag);
    _u16(n.length);
    _b.add(n);
    _u16(value.length);
    _b.add(value);
  }

  void string(int tag, String name, String value) {
    // Names and text values are limited to 255 octets; cut on a character boundary.
    var bytes = utf8.encode(value);
    if (tag == IppTag.name && bytes.length > 255) {
      var cut = 255;
      while (cut > 0 && bytes[cut] & 0xc0 == 0x80) {
        cut--;
      }
      bytes = bytes.sublist(0, cut);
    }
    _attribute(tag, name, bytes);
  }

  void strings(int tag, String name, List<String> values) {
    for (final (i, v) in values.indexed) {
      string(tag, i == 0 ? name : '', v);
    }
  }

  static List<int> _int(int v) => (ByteData(4)..setInt32(0, v)).buffer.asUint8List();

  void integer(String name, int value, {int tag = IppTag.integer}) => _attribute(tag, name, _int(value));

  void boolean(String name, bool value) => _attribute(IppTag.boolean, name, [value ? 1 : 0]);

  void resolution(String name, int dpi) =>
      _attribute(IppTag.resolution, name, [..._int(dpi), ..._int(dpi), 3]);

  /// Writes a collection. Values may be int, String (sent as keyword) or a nested map.
  void collection(String name, Map<String, Object> members) {
    _attribute(IppTag.beginCollection, name, const []);
    members.forEach((key, value) {
      _attribute(IppTag.memberName, '', utf8.encode(key));
      switch (value) {
        case int v:
          _attribute(IppTag.integer, '', _int(v));
        case String v:
          _attribute(IppTag.keyword, '', utf8.encode(v));
        case Map<String, Object> v:
          collection('', v);
        default:
          throw ArgumentError.value(value, key);
      }
    });
    _attribute(IppTag.endCollection, '', const []);
  }

  Uint8List finish() {
    _b.addByte(IppTag.end);
    return _b.takeBytes();
  }
}

IppResponse parseIpp(Uint8List data) {
  var at = 0;
  Never broken() => throw IppException('The printer sent an answer this app could not read.');
  int u8() => at < data.length ? data[at++] : broken();
  int u16() => u8() << 8 | u8();
  Uint8List take(int n) {
    if (at + n > data.length) broken();
    at += n;
    return Uint8List.sublistView(data, at - n, at);
  }

  Object? decode(int tag, Uint8List v) {
    final d = ByteData.sublistView(v);
    switch (tag) {
      case IppTag.integer || IppTag.enumeration:
        return v.length == 4 ? d.getInt32(0) : broken();
      case IppTag.boolean:
        return v.length == 1 ? v[0] != 0 : broken();
      case IppTag.range:
        return v.length == 8 ? IppRange(d.getInt32(0), d.getInt32(4)) : broken();
      case IppTag.resolution:
        if (v.length != 9) broken();
        final perCm = v[8] == 4;
        int dpi(int r) => perCm ? (r * 2.54).round() : r;
        return IppResolution(dpi(d.getInt32(0)), dpi(d.getInt32(4)));
      case 0x35 || 0x36: // text or name with a language in front
        if (v.length < 4) broken();
        final skip = 2 + d.getUint16(0);
        if (skip + 2 > v.length) broken();
        return utf8.decode(v.sublist(skip + 2), allowMalformed: true);
      case >= 0x40 && < 0x60:
        return utf8.decode(v, allowMalformed: true);
      case >= 0x10 && < 0x20: // unknown, no-value and friends
        return null;
      default:
        return v;
    }
  }

  IppAttributes readCollection(int depth) {
    if (depth > 8) broken();
    final result = <String, List<Object?>>{};
    var member = '';
    while (true) {
      final tag = u8();
      take(u16());
      final value = take(u16());
      if (tag == IppTag.endCollection) return result;
      if (tag == IppTag.memberName) {
        member = utf8.decode(value, allowMalformed: true);
        result[member] = [];
      } else {
        (result[member] ??= []).add(
          tag == IppTag.beginCollection ? readCollection(depth + 1) : decode(tag, value),
        );
      }
    }
  }

  take(2);
  final status = u16();
  take(4);
  final groups = <(int, IppAttributes)>[];
  var name = '';
  while (at < data.length) {
    final tag = u8();
    if (tag == IppTag.end) break;
    if (tag < 0x10) {
      groups.add((tag, {}));
      continue;
    }
    if (groups.isEmpty) broken();
    final n = take(u16());
    final value = take(u16());
    if (n.isNotEmpty) name = utf8.decode(n, allowMalformed: true);
    (groups.last.$2[name] ??= []).add(
      tag == IppTag.beginCollection ? readCollection(0) : decode(tag, value),
    );
  }
  return IppResponse(status, groups);
}

/// Talks IPP over HTTP to one printer address.
class IppClient {
  IppClient(this.uri)
    : _http = HttpClient()
        ..connectionTimeout = const Duration(seconds: 6)
        ..findProxy = ((_) => 'DIRECT')
        // Printers sign their own certificates, so there is nothing to verify against.
        ..badCertificateCallback = ((_, _, _) => true);

  /// An ipp:// or ipps:// address.
  final Uri uri;
  final HttpClient _http;

  Uri get _httpUri => uri.replace(
    scheme: uri.scheme == 'ipps' ? 'https' : 'http',
    port: uri.hasPort ? uri.port : 631,
  );

  void close() => _http.close(force: true);

  Future<IppResponse> send(
    Uint8List head, {
    File? document,
    void Function(double)? onProgress,
    Duration timeout = const Duration(seconds: 12),
  }) async {
    final size = document == null ? 0 : await document.length();
    final request = await _http.postUrl(_httpUri);
    request.headers
      ..contentType = ContentType('application', 'ipp')
      ..set(HttpHeaders.acceptEncodingHeader, 'identity')
      ..set(HttpHeaders.userAgentHeader, 'JustPrint/1.0');
    request.contentLength = head.length + size;
    request.add(head);
    if (document != null) {
      var sent = 0;
      await request.addStream(
        document.openRead().map((chunk) {
          sent += chunk.length;
          onProgress?.call(sent / size);
          return chunk;
        }),
      );
    }
    final response = await request.close().timeout(timeout);
    final body = await response
        .fold(BytesBuilder(copy: false), (b, chunk) => b..add(chunk))
        .timeout(timeout);
    if (response.statusCode != 200) {
      throw IppException(switch (response.statusCode) {
        401 || 403 => 'The printer wants a password. Turn off print authentication on the printer to use it here.',
        404 => 'The printer has no print service at this address.',
        426 => 'The printer only accepts secure connections.',
        _ => 'The printer refused the connection (HTTP ${response.statusCode}).',
      });
    }
    return parseIpp(body.takeBytes());
  }
}
