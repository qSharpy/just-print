import 'package:material_ui/material_ui.dart';

/// Process cyan, printer black and paper white: the app is coloured like the thing it does.
abstract final class Inks {
  static const cyan = Color(0xff00aeef);
  static const cyanDeep = Color(0xff0077a8);
  static const black = Color(0xff101418);
  static const magenta = Color(0xffd6006d);
  static const paper = Color(0xffffffff);
  static const wrong = Color(0xffc62828);
  static const right = Color(0xff1b7f3b);
}

ThemeData appTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final scheme = ColorScheme.fromSeed(seedColor: Inks.cyan, brightness: brightness).copyWith(
    primary: dark ? Inks.cyan : Inks.black,
    onPrimary: dark ? Inks.black : Colors.white,
    secondary: dark ? Inks.cyan : Inks.cyanDeep,
    secondaryContainer: dark ? const Color(0xff0a4259) : const Color(0xffcdeffc),
    onSecondaryContainer: dark ? const Color(0xffd6f3ff) : Inks.black,
    surface: dark ? const Color(0xff14191d) : Colors.white,
    onSurface: dark ? const Color(0xfff1f4f6) : Inks.black,
    onSurfaceVariant: dark ? const Color(0xffa9b4bc) : const Color(0xff55616a),
    surfaceContainerLow: dark ? const Color(0xff1b2126) : const Color(0xfff3f6f8),
    surfaceContainer: dark ? const Color(0xff20272c) : const Color(0xffedf1f4),
    surfaceContainerHigh: dark ? const Color(0xff283037) : const Color(0xffe3e9ed),
    outlineVariant: dark ? const Color(0xff333d44) : const Color(0xffd9e0e5),
    error: dark ? const Color(0xffff8a80) : Inks.wrong,
  );
  final base = ThemeData(colorScheme: scheme, fontFamily: 'InstrumentSans', brightness: brightness);
  const pill = StadiumBorder();
  return base.copyWith(
    scaffoldBackgroundColor: scheme.surface,
    textTheme: base.textTheme.copyWith(
      headlineMedium: base.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w700, letterSpacing: -0.6),
      titleLarge: base.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700, letterSpacing: -0.3),
      titleMedium: base.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
      labelLarge: base.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w600),
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: scheme.surface,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: base.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700, color: scheme.onSurface),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(64, 54),
        shape: pill,
        textStyle: const TextStyle(fontFamily: 'InstrumentSans', fontSize: 17, fontWeight: FontWeight.w700),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(64, 50),
        shape: pill,
        foregroundColor: scheme.onSurface,
        side: BorderSide(color: scheme.outlineVariant, width: 1.5),
        textStyle: const TextStyle(fontFamily: 'InstrumentSans', fontSize: 15, fontWeight: FontWeight.w600),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        minimumSize: const Size(48, 48),
        foregroundColor: scheme.secondary,
        textStyle: const TextStyle(fontFamily: 'InstrumentSans', fontSize: 15, fontWeight: FontWeight.w600),
      ),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: scheme.surface,
      showDragHandle: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(26))),
    ),
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
    sliderTheme: SliderThemeData(
      activeTrackColor: scheme.secondary,
      thumbColor: scheme.secondary,
      inactiveTrackColor: scheme.surfaceContainerHigh,
    ),
    dividerTheme: DividerThemeData(color: scheme.outlineVariant, space: 1),
  );
}

/// Whether this is a phone on its side, where the controls go next to the page because there is no
/// room for them below it.
bool isSideways(BuildContext context) {
  final size = MediaQuery.sizeOf(context);
  return size.width > size.height && size.height < 560;
}

/// The controls of a page: below it, or beside it on a phone on its side.
class ControlPanel extends StatelessWidget {
  const ControlPanel({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final beside = isSideways(context);
    final screen = MediaQuery.of(context);
    const round = Radius.circular(26);
    return ConstrainedBox(
      // With large text the controls would push the page off the screen, so there they scroll.
      constraints: beside
          ? BoxConstraints.tightFor(
              width: (screen.size.width * 0.48).clamp(280, 420) + screen.padding.right,
              height: double.infinity,
            )
          : BoxConstraints(maxHeight: (screen.size.height - screen.padding.top) * 0.56),
      child: Material(
        color: Theme.of(context).colorScheme.surface,
        borderRadius: beside ? const BorderRadius.only(topLeft: round) : const BorderRadius.vertical(top: round),
        clipBehavior: Clip.antiAlias,
        child: SafeArea(
          top: false,
          left: !beside,
          child: SingleChildScrollView(child: child),
        ),
      ),
    );
  }
}

/// A button label that shrinks rather than breaks when the phone's text size is large.
class ShrinkLabel extends StatelessWidget {
  const ShrinkLabel(this.text, {super.key, this.size, this.weight});
  final String text;
  final double? size;
  final FontWeight? weight;
  @override
  Widget build(BuildContext context) => FittedBox(
    fit: BoxFit.scaleDown,
    child: Text(
      text,
      maxLines: 1,
      softWrap: false,
      style: TextStyle(fontSize: size, fontWeight: weight),
    ),
  );
}
