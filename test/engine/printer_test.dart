import 'package:bonsoir/bonsoir.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_print/engine/discovery.dart';
import 'package:just_print/engine/ipp.dart';
import 'package:just_print/engine/media.dart';
import 'package:just_print/engine/printer.dart';
import 'package:just_print/l10n/app_localizations_en.dart';
import 'package:just_print/l10n/app_localizations_ro.dart';

void main() {
  test('a printer found by Bonjour gets a usable address', () {
    final ref = refFromService(
      BonsoirService(
        name: 'Xerox WorkCentre 3025 (24:DE:B1)',
        type: '_ipp._tcp',
        port: 631,
        hostAddresses: const ['fe80::1', '192.168.1.40'],
        attributes: const {'rp': 'ipp/print', 'ty': 'Xerox WorkCentre 3025', 'UUID': 'ABC-1'},
      ),
    )!;
    expect(ref.uri.toString(), 'ipp://192.168.1.40:631/ipp/print');
    expect(ref.id, 'abc-1');
  });

  test('the hardware address is left out of the printer name', () {
    String short(String name) => PrinterRef(id: '', name: name, uri: Uri()).shortName;
    expect(short('Xerox WorkCentre 3025 (24:DE:B1)'), 'Xerox WorkCentre 3025');
    expect(short('Xerox WorkCentre 3025 (XRX00AABBCCDDEE)'), 'Xerox WorkCentre 3025');
    expect(short('EPSON L18050 Series'), 'EPSON L18050 Series');
    expect(short('Printer (Office)'), 'Printer (Office)');
    expect(short('(24:DE:B1)'), '(24:DE:B1)');
  });

  test('a service that has not been resolved yet is ignored', () {
    expect(refFromService(BonsoirService(name: 'x', type: '_ipp._tcp', port: 0)), null);
  });

  test('a printer without a known format is recognised as such', () {
    final caps = PrinterCaps.fromIpp({
      'document-format-supported': ['application/octet-stream', 'application/x-QPDL'],
    });
    expect(caps.delivery, null);
  });

  test('resolution stays sensible', () {
    final epson = PrinterCaps.fromIpp({
      'document-format-supported': ['image/urf'],
      'color-supported': [true],
      'urf-supported': ['SRGB24', 'W8', 'RS360-720'],
    });
    expect(epson.resolutionFor(paper: Paper.a4, color: true, quality: PrintQuality.normal), 360);
    expect(epson.resolutionFor(paper: Paper.a4, color: true, quality: PrintQuality.best), 720);
    // A3+ at 720 dpi would be over 380 MB.
    final big = Paper.known.firstWhere((p) => p.label == 'A3+');
    expect(epson.resolutionFor(paper: big, color: true, quality: PrintQuality.best), 360);
  });

  test('paper names are read, ranges are not', () {
    expect(Paper.fromKeyword('iso_a4_210x297mm')!.label, 'A4');
    expect(Paper.fromKeyword('na_letter_8.5x11in')!.width, 21590);
    expect(Paper.fromKeyword('custom_min_76x127mm'), null);
    expect(Paper.fromKeyword('arch_b_12x18in')!.label, '12 × 18 in');
    expect(Paper.fromKeyword('auto'), null);
  });

  test('broken answers are refused, not crashed on', () {
    final good = IppRequest(IppOp.getPrinterAttributes, Uri.parse('ipp://x/ipp/print')).finish();
    for (var n = 0; n < good.length; n++) {
      try {
        parseIpp(good.sublist(0, n));
      } on IppException catch (_) {}
    }
  });

  test('printer worries are put in words', () {
    final reason = describeReasons(['media-empty-error'])!;
    expect(reason(AppLocalizationsEn()), 'Out of paper');
    expect(reason(AppLocalizationsRo()), 'Nu mai are hârtie');
    expect(describeReasons(['none']), null);
  });
}
