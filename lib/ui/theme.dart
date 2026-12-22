import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Colours of the vault: enamelled plate, black dial, one yellow index.
///
/// Yellow marks a position on a scale and nothing else. Red and green only
/// ever mean "bad" and "good".
@immutable
final class Palette extends ThemeExtension<Palette> {
  const Palette({
    required this.ground,
    required this.plate,
    required this.raised,
    required this.line,
    required this.ink,
    required this.inkSoft,
    required this.dial,
    required this.onDial,
    required this.index,
    required this.stop,
    required this.go,
  });

  final Color ground;
  final Color plate;
  final Color raised;
  final Color line;
  final Color ink;
  final Color inkSoft;
  final Color dial;
  final Color onDial;
  final Color index;
  final Color stop;
  final Color go;

  static const light = Palette(
    ground: Color(0xFFC9CEC8),
    plate: Color(0xFFDCE0DA),
    raised: Color(0xFFE8EBE6),
    line: Color(0xFFA9B1AA),
    ink: Color(0xFF161918),
    inkSoft: Color(0xFF46504B),
    dial: Color(0xFF1B1E1D),
    onDial: Color(0xFFF0F2EE),
    index: Color(0xFFF2B705),
    stop: Color(0xFFA62314),
    go: Color(0xFF195C3B),
  );

  static const dark = Palette(
    ground: Color(0xFF202624),
    plate: Color(0xFF2A312F),
    raised: Color(0xFF343C39),
    line: Color(0xFF465049),
    ink: Color(0xFFE6EAE5),
    inkSoft: Color(0xFFA7B2AC),
    dial: Color(0xFF0F1211),
    onDial: Color(0xFFF0F2EE),
    index: Color(0xFFF2B705),
    stop: Color(0xFFFF8A75),
    go: Color(0xFF7CCB9B),
  );

  @override
  Palette copyWith() => this;

  @override
  Palette lerp(Palette? other, double t) {
    if (other == null) return this;
    Color mix(Color a, Color b) => Color.lerp(a, b, t)!;
    return Palette(
      ground: mix(ground, other.ground),
      plate: mix(plate, other.plate),
      raised: mix(raised, other.raised),
      line: mix(line, other.line),
      ink: mix(ink, other.ink),
      inkSoft: mix(inkSoft, other.inkSoft),
      dial: mix(dial, other.dial),
      onDial: mix(onDial, other.onDial),
      index: mix(index, other.index),
      stop: mix(stop, other.stop),
      go: mix(go, other.go),
    );
  }
}

/// Archivo has a width axis, so hierarchy comes from one family: wide for
/// titles, narrow for the numerals engraved on keys and scales.
abstract final class Face {
  static TextStyle _archivo(
    double size, {
    required double weight,
    double width = 100,
    double height = 1.35,
    double spacing = 0,
  }) => TextStyle(
    fontFamily: 'Archivo',
    fontSize: size,
    height: height,
    letterSpacing: spacing,
    fontVariations: [
      FontVariation('wght', weight),
      FontVariation('wdth', width),
    ],
  );

  static final title = _archivo(28, weight: 640, width: 112, height: 1.15);
  static final heading = _archivo(18, weight: 620, width: 106, height: 1.25);
  static final body = _archivo(16, weight: 430);
  static final strong = _archivo(16, weight: 580);
  static final label = _archivo(14, weight: 560);
  static final small = _archivo(13.5, weight: 430);
  static final key = _archivo(30, weight: 480, width: 84, height: 1);
  static final numeral = _archivo(13, weight: 560, width: 80, height: 1);
  static const mono = TextStyle(
    fontFamily: 'B612Mono',
    fontSize: 16,
    height: 1.5,
  );
}

extension ThemeOf on BuildContext {
  Palette get palette => Theme.of(this).extension<Palette>()!;
  bool get reduceMotion => MediaQuery.disableAnimationsOf(this);
}

const double kRadius = 6;
const double kGutter = 20;

/// Widest a column of text or controls may get, on tablets and in landscape.
const double kColumn = 560;

ThemeData buildTheme(Palette p, Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final shape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(kRadius),
  );
  final scheme = ColorScheme(
    brightness: brightness,
    primary: p.ink,
    onPrimary: p.ground,
    secondary: p.inkSoft,
    onSecondary: p.ground,
    error: p.stop,
    onError: p.raised,
    surface: p.ground,
    onSurface: p.ink,
    onSurfaceVariant: p.inkSoft,
    surfaceContainerLowest: p.ground,
    surfaceContainerLow: p.plate,
    surfaceContainer: p.plate,
    surfaceContainerHigh: p.plate,
    surfaceContainerHighest: p.raised,
    outline: p.line,
    outlineVariant: p.line,
    inverseSurface: p.dial,
    onInverseSurface: p.onDial,
    inversePrimary: p.index,
    surfaceTint: Colors.transparent,
    shadow: Colors.black,
  );
  final text = TextTheme(
    headlineMedium: Face.title,
    titleLarge: Face.heading,
    titleMedium: Face.strong,
    titleSmall: Face.label,
    bodyLarge: Face.body,
    bodyMedium: Face.body,
    bodySmall: Face.small,
    labelLarge: Face.strong,
    labelMedium: Face.label,
    labelSmall: Face.numeral,
  ).apply(bodyColor: p.ink, displayColor: p.ink);

  OutlineInputBorder border(Color color, [double width = 1]) =>
      OutlineInputBorder(
        borderRadius: BorderRadius.circular(kRadius),
        borderSide: BorderSide(color: color, width: width),
      );
  // On dark ground a black button would vanish, so it swaps to light enamel.
  final action = dark ? p.onDial : p.dial;
  final onAction = dark ? p.dial : p.onDial;
  final buttonSize = WidgetStateProperty.all(const Size(64, 52));

  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: scheme,
    scaffoldBackgroundColor: p.ground,
    canvasColor: p.ground,
    fontFamily: 'Archivo',
    textTheme: text,
    extensions: [p],
    splashFactory: InkRipple.splashFactory,
    splashColor: p.ink.withValues(alpha: 0.06),
    highlightColor: p.ink.withValues(alpha: 0.05),
    dividerTheme: DividerThemeData(color: p.line, thickness: 1, space: 1),
    iconTheme: IconThemeData(color: p.ink, size: 24),
    appBarTheme: AppBarTheme(
      backgroundColor: p.ground,
      foregroundColor: p.ink,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: Face.heading.copyWith(color: p.ink),
      systemOverlayStyle: SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        systemNavigationBarColor: Colors.transparent,
        systemNavigationBarContrastEnforced: false,
        statusBarIconBrightness: dark ? Brightness.light : Brightness.dark,
        systemNavigationBarIconBrightness: dark
            ? Brightness.light
            : Brightness.dark,
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: ButtonStyle(
        minimumSize: buttonSize,
        shape: WidgetStateProperty.all(shape),
        textStyle: WidgetStateProperty.all(Face.strong),
        backgroundColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.disabled) ? p.line : action,
        ),
        foregroundColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.disabled) ? p.inkSoft : onAction,
        ),
        overlayColor: WidgetStateProperty.all(onAction.withValues(alpha: 0.1)),
        elevation: WidgetStateProperty.all(0),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: ButtonStyle(
        minimumSize: buttonSize,
        shape: WidgetStateProperty.all(shape),
        textStyle: WidgetStateProperty.all(Face.strong),
        foregroundColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.disabled) ? p.inkSoft : p.ink,
        ),
        side: WidgetStateProperty.all(BorderSide(color: p.inkSoft)),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: ButtonStyle(
        minimumSize: WidgetStateProperty.all(const Size(48, 48)),
        shape: WidgetStateProperty.all(shape),
        textStyle: WidgetStateProperty.all(Face.strong),
        foregroundColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.disabled) ? p.inkSoft : p.ink,
        ),
      ),
    ),
    inputDecorationTheme: InputDecorationThemeData(
      filled: true,
      fillColor: p.raised,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 15),
      hintStyle: Face.body.copyWith(color: p.inkSoft),
      errorStyle: Face.small.copyWith(color: p.stop),
      errorMaxLines: 3,
      helperStyle: Face.small.copyWith(color: p.inkSoft),
      helperMaxLines: 3,
      border: border(p.line),
      enabledBorder: border(p.line),
      focusedBorder: border(p.ink, 2),
      errorBorder: border(p.stop),
      focusedErrorBorder: border(p.stop, 2),
    ),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: p.ink,
      selectionColor: p.index.withValues(alpha: 0.4),
      selectionHandleColor: p.ink,
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? p.index : p.inkSoft,
      ),
      trackColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? p.dial : p.plate,
      ),
      trackOutlineColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) && !dark ? p.dial : p.inkSoft,
      ),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: p.plate,
      modalBarrierColor: Colors.black.withValues(alpha: 0.5),
      elevation: 0,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(12)),
      ),
      constraints: const BoxConstraints(maxWidth: kColumn),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: p.plate,
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      titleTextStyle: Face.heading.copyWith(color: p.ink),
      contentTextStyle: Face.body.copyWith(color: p.ink),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: p.dial,
      contentTextStyle: Face.body.copyWith(color: p.onDial),
      actionTextColor: p.index,
      behavior: SnackBarBehavior.floating,
      shape: shape,
      elevation: 0,
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: p.raised,
      elevation: 3,
      shape: shape,
      textStyle: Face.body.copyWith(color: p.ink),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: p.ink,
      linearTrackColor: p.line,
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: p.dial,
        borderRadius: BorderRadius.circular(4),
      ),
      textStyle: Face.small.copyWith(color: p.onDial),
    ),
  );
}
