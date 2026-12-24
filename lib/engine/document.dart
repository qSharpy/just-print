/// The things a person prints: PDFs and pictures, seen as one list of pages.
library;

import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:pdfrx/pdfrx.dart';

import 'layout.dart';
import 'media.dart';
import 'pixels.dart';

enum SourceKind { pdf, image }

class SourceFile {
  const SourceFile({required this.path, required this.name, required this.kind});
  final String path;
  final String name;
  final SourceKind kind;

  Map<String, Object?> toJson() => {'path': path, 'name': name, 'kind': kind.name};
  factory SourceFile.fromJson(Map<String, Object?> j) => SourceFile(
    path: j['path'] as String,
    name: j['name'] as String,
    kind: SourceKind.values.byName(j['kind'] as String),
  );

  /// Looks at the first bytes rather than trusting the file's name.
  static Future<SourceFile> detect(String path, {String? name}) async {
    final file = await File(path).open();
    final Uint8List head;
    try {
      head = await file.read(1024);
    } finally {
      await file.close();
    }
    final isPdf = String.fromCharCodes(head).contains('%PDF-');
    return SourceFile(
      path: path,
      name: name ?? path.split(Platform.pathSeparator).last,
      kind: isPdf ? SourceKind.pdf : SourceKind.image,
    );
  }
}

class UnreadableFile implements Exception {
  UnreadableFile(this.message);
  final String message;
  @override
  String toString() => message;
}

/// One printable page of an opened document.
abstract class DocPage {
  /// Size in the source's own units: PDF points or pixels.
  ui.Size get size;

  /// Natural size on paper, in hundredths of a millimetre.
  ui.Size get natural;

  /// A picture for the screen, at most [longEdge] pixels long.
  Future<ui.Image> preview(int longEdge);

  PageLayout layout(Paper paper, PaperMargins margins, PageEdit edit) => PageLayout.resolve(
    contentSize: size,
    naturalSize: natural,
    paper: paper,
    margins: margins,
    edit: edit,
  );
}

class PdfDocPage extends DocPage {
  PdfDocPage(this.page);
  final PdfPage page;

  @override
  ui.Size get size => ui.Size(page.width, page.height);
  @override
  ui.Size get natural => size * (2540 / 72);

  @override
  Future<ui.Image> preview(int longEdge) async {
    final k = longEdge / math.max(page.width, page.height);
    final image = await page.render(fullWidth: page.width * k, fullHeight: page.height * k);
    if (image == null) throw UnreadableFile('This page could not be shown.');
    try {
      return await _toImage(image.pixels, image.width, image.height);
    } finally {
      image.dispose();
    }
  }
}

class ImageDocPage extends DocPage {
  ImageDocPage(this.path, this.size);
  final String path;
  @override
  final ui.Size size;
  @override
  ui.Size get natural => size * (2540 / 300);

  @override
  Future<ui.Image> preview(int longEdge) => _decode(path, longEdge);

  /// The picture's pixels for printing.
  Future<Bitmap> pixels({int longEdge = 7000}) async {
    final image = await _decode(path, longEdge);
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      return Bitmap(image.width, image.height, data!.buffer.asUint8List());
    } finally {
      image.dispose();
    }
  }
}

Future<ui.Image> _toImage(Uint8List bgra, int width, int height) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(bgra);
  final descriptor = ui.ImageDescriptor.raw(
    buffer,
    width: width,
    height: height,
    pixelFormat: ui.PixelFormat.bgra8888,
  );
  final codec = await descriptor.instantiateCodec();
  final frame = await codec.getNextFrame();
  codec.dispose();
  descriptor.dispose();
  buffer.dispose();
  return frame.image;
}

Future<ui.Image> _decode(String path, int longEdge) async {
  try {
    final buffer = await ui.ImmutableBuffer.fromFilePath(path);
    final codec = await ui.instantiateImageCodecWithSize(
      buffer,
      getTargetSize: (w, h) {
        final long = math.max(w, h);
        if (long <= longEdge) return const ui.TargetImageSize();
        return w >= h ? ui.TargetImageSize(width: longEdge) : ui.TargetImageSize(height: longEdge);
      },
    );
    final frame = await codec.getNextFrame();
    codec.dispose();
    return frame.image;
  } catch (_) {
    throw UnreadableFile('This picture could not be opened. It may be damaged or in a format the phone cannot read.');
  }
}

class PrintDocument {
  PrintDocument._(this.title, this.files, this.pages, this._open);
  final String title;
  final List<SourceFile> files;
  final List<DocPage> pages;
  final List<PdfDocument> _open;

  bool get isPhotos => files.every((f) => f.kind == SourceKind.image);

  /// Opens files as one document. [password] is asked again until it fits or it returns null.
  static Future<PrintDocument> open(
    List<SourceFile> files, {
    Future<String?> Function()? password,
  }) async {
    final pages = <DocPage>[];
    final open = <PdfDocument>[];
    try {
      for (final f in files) {
        switch (f.kind) {
          case SourceKind.pdf:
            final PdfDocument doc;
            try {
              doc = await PdfDocument.openFile(f.path, passwordProvider: password);
            } on PdfPasswordException {
              throw UnreadableFile('"${f.name}" is locked with a password.');
            } catch (_) {
              throw UnreadableFile('"${f.name}" could not be opened. The file may be damaged.');
            }
            open.add(doc);
            pages.addAll(doc.pages.map(PdfDocPage.new));
          case SourceKind.image:
            // Decoding small is cheap and gives the shape after the camera's rotation is applied.
            final probe = await _decode(f.path, 1 << 20);
            pages.add(ImageDocPage(f.path, ui.Size(probe.width.toDouble(), probe.height.toDouble())));
            probe.dispose();
        }
      }
      if (pages.isEmpty) throw UnreadableFile('There are no pages in this file.');
    } catch (_) {
      for (final d in open) {
        await d.dispose();
      }
      rethrow;
    }
    final first = files.first.name;
    return PrintDocument._(files.length == 1 ? first : '$first and ${files.length - 1} more', files, pages, open);
  }

  Future<void> close() async {
    for (final d in _open) {
      await d.dispose();
    }
  }
}
