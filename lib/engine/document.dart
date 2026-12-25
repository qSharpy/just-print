/// The things a person prints: PDFs and pictures, seen as one list of pages.
library;

import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:pdfrx/pdfrx.dart';

import '../l10n/app_localizations_en.dart';
import '../l10n/l10n.dart';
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
  final Message message;
  @override
  String toString() => message(AppLocalizationsEn());
}

/// One printable page of an opened document.
abstract class DocPage {
  /// Size in the source's own units: PDF points or pixels.
  ui.Size get size;

  /// Natural size on paper, in hundredths of a millimetre.
  ui.Size get natural;

  /// A picture for the screen, at most [longEdge] pixels long.
  Future<ui.Image> preview(int longEdge);

  PageLayout layout(Paper paper, PaperMargins margins, PageEdit edit) =>
      PageLayout.resolve(contentSize: size, naturalSize: natural, paper: paper, margins: margins, edit: edit);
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
    if (image == null) throw UnreadableFile((l) => l.errorPageNotShown);
    try {
      return await _toImage(image.pixels, image.width, image.height);
    } finally {
      image.dispose();
    }
  }
}

class ImageDocPage extends DocPage {
  ImageDocPage(this.file, this.size);
  final SourceFile file;
  @override
  final ui.Size size;
  @override
  ui.Size get natural => size * (2540 / 300);

  @override
  Future<ui.Image> preview(int longEdge) => _decode(file, longEdge);

  /// The picture's pixels for printing.
  Future<Bitmap> pixels({int longEdge = 7000}) async {
    final image = await _decode(file, longEdge);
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
  final descriptor = ui.ImageDescriptor.raw(buffer, width: width, height: height, pixelFormat: ui.PixelFormat.bgra8888);
  final codec = await descriptor.instantiateCodec();
  final frame = await codec.getNextFrame();
  codec.dispose();
  descriptor.dispose();
  buffer.dispose();
  return frame.image;
}

Future<ui.Image> _decode(SourceFile file, int longEdge, {void Function(int, int)? stored}) async {
  try {
    final buffer = await ui.ImmutableBuffer.fromFilePath(file.path);
    final codec = await ui.instantiateImageCodecWithSize(
      buffer,
      getTargetSize: (w, h) {
        stored?.call(w, h);
        final long = math.max(w, h);
        // A strip would be left with no width at all.
        if (long <= longEdge || math.min(w, h) * longEdge < long) return const ui.TargetImageSize();
        return w >= h ? ui.TargetImageSize(width: longEdge) : ui.TargetImageSize(height: longEdge);
      },
    );
    final frame = await codec.getNextFrame();
    codec.dispose();
    return frame.image;
  } catch (_) {
    throw UnreadableFile((l) => l.errorPicture(file.name));
  }
}

/// A picture's size without holding all of it in memory, which for a large photo is hundreds of
/// megabytes. The small copy shows the shape after the camera's rotation is applied.
Future<ui.Size> _sizeOf(SourceFile file) async {
  var width = 0, height = 0;
  final small = await _decode(
    file,
    256,
    stored: (w, h) {
      width = w;
      height = h;
    },
  );
  final turned = (small.width > small.height) != (width > height) && small.width != small.height;
  small.dispose();
  return turned ? ui.Size(height.toDouble(), width.toDouble()) : ui.Size(width.toDouble(), height.toDouble());
}

class PrintDocument {
  PrintDocument._(this.files, this.pages, this._open);
  final List<SourceFile> files;
  final List<DocPage> pages;
  final List<PdfDocument> _open;

  bool get isPhotos => files.every((f) => f.kind == SourceKind.image);

  String title(AppLocalizations l) =>
      files.length == 1 ? files.first.name : l.filesTogether(files.first.name, files.length - 1);

  /// Opens files as one document. [password] is asked for each locked file, [again] after a wrong
  /// one, until it fits or it returns null.
  static Future<PrintDocument> open(
    List<SourceFile> files, {
    Future<String?> Function(String file, {required bool again})? password,
  }) async {
    final pages = <DocPage>[];
    final open = <PdfDocument>[];
    try {
      for (final f in files) {
        switch (f.kind) {
          case SourceKind.pdf:
            final PdfDocument doc;
            var tries = 0;
            try {
              doc = await PdfDocument.openFile(
                f.path,
                passwordProvider: password == null ? null : () => password(f.name, again: tries++ > 0),
              );
            } on PdfPasswordException {
              throw UnreadableFile((l) => l.errorFileLocked(f.name));
            } catch (_) {
              throw UnreadableFile((l) => l.errorFileDamaged(f.name));
            }
            open.add(doc);
            pages.addAll(doc.pages.map(PdfDocPage.new));
          case SourceKind.image:
            pages.add(ImageDocPage(f, await _sizeOf(f)));
        }
      }
      if (pages.isEmpty) throw UnreadableFile((l) => l.errorNoPages);
    } catch (_) {
      for (final d in open) {
        await d.dispose();
      }
      rethrow;
    }
    return PrintDocument._(files, pages, open);
  }

  Future<void> close() async {
    for (final d in _open) {
      await d.dispose();
    }
  }
}
