import 'package:flutter/material.dart';

/// etolv brand palette, sampled from the official logo.
class EtolvBrand {
  const EtolvBrand._();

  static const blue = Color(0xFF0086D7);
  static const red = Color(0xFFD43635);
  static const ink = Color(0xFF0F2233);
  static const logoAsset = 'assets/branding/etolv_logo.png';
}

/// Semantic status colours: green success, red failure, orange warning,
/// gray not-checked. Exposed as a ThemeExtension so every widget agrees.
@immutable
class StatusColors extends ThemeExtension<StatusColors> {
  const StatusColors({
    required this.success,
    required this.failure,
    required this.warning,
    required this.neutral,
    required this.info,
  });

  final Color success;
  final Color failure;
  final Color warning;
  final Color neutral;
  final Color info;

  static const light = StatusColors(
    success: Color(0xFF1E8E4E),
    failure: Color(0xFFD32F2F),
    warning: Color(0xFFE67E00),
    neutral: Color(0xFF8A94A0),
    info: EtolvBrand.blue,
  );

  static const dark = StatusColors(
    success: Color(0xFF4CC38A),
    failure: Color(0xFFFF6B6B),
    warning: Color(0xFFFFA94D),
    neutral: Color(0xFF8A94A0),
    info: Color(0xFF4DB3F0),
  );

  static StatusColors of(BuildContext context) => Theme.of(context).extension<StatusColors>()!;

  @override
  StatusColors copyWith({Color? success, Color? failure, Color? warning, Color? neutral, Color? info}) => StatusColors(
    success: success ?? this.success,
    failure: failure ?? this.failure,
    warning: warning ?? this.warning,
    neutral: neutral ?? this.neutral,
    info: info ?? this.info,
  );

  @override
  StatusColors lerp(StatusColors? other, double t) {
    if (other == null) return this;
    return StatusColors(
      success: Color.lerp(success, other.success, t)!,
      failure: Color.lerp(failure, other.failure, t)!,
      warning: Color.lerp(warning, other.warning, t)!,
      neutral: Color.lerp(neutral, other.neutral, t)!,
      info: Color.lerp(info, other.info, t)!,
    );
  }
}

class EtolvTheme {
  const EtolvTheme._();

  // Segoe UI covers Arabic on Windows; these cover it on Linux.
  static const _arabicFallback = ['Noto Sans Arabic', 'Noto Naskh Arabic', 'Noto Kufi Arabic', 'DejaVu Sans'];

  static ThemeData light() => _build(Brightness.light);
  static ThemeData dark() => _build(Brightness.dark);

  static ThemeData _build(Brightness brightness) {
    final isDark = brightness == Brightness.dark;
    final scheme = ColorScheme.fromSeed(
      seedColor: EtolvBrand.blue,
      brightness: brightness,
      primary: isDark ? const Color(0xFF4DB3F0) : EtolvBrand.blue,
      onPrimary: isDark ? const Color(0xFF00243D) : Colors.white,
      surface: isDark ? const Color(0xFF111A23) : Colors.white,
    );
    final background = isDark ? const Color(0xFF0B1219) : const Color(0xFFF3F6F9);
    final border = isDark ? const Color(0xFF243241) : const Color(0xFFDDE4EB);
    final radius = BorderRadius.circular(10);

    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      brightness: brightness,
      scaffoldBackgroundColor: background,
      fontFamily: 'Segoe UI',
      fontFamilyFallback: _arabicFallback,
      dividerColor: border,
      extensions: [isDark ? StatusColors.dark : StatusColors.light],
      cardTheme: CardThemeData(
        elevation: 0,
        color: scheme.surface,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: border),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        isDense: true,
        filled: true,
        fillColor: isDark ? const Color(0xFF16212C) : const Color(0xFFF8FAFC),
        border: OutlineInputBorder(
          borderRadius: radius,
          borderSide: BorderSide(color: border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: radius,
          borderSide: BorderSide(color: border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: radius,
          borderSide: BorderSide(color: scheme.primary, width: 1.6),
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(0, 46),
          padding: const EdgeInsets.symmetric(horizontal: 20),
          shape: RoundedRectangleBorder(borderRadius: radius),
          textStyle: const TextStyle(
            fontFamily: 'Segoe UI',
            fontFamilyFallback: _arabicFallback,
            fontSize: 14,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(0, 46),
          padding: const EdgeInsets.symmetric(horizontal: 18),
          shape: RoundedRectangleBorder(borderRadius: radius),
          side: BorderSide(color: border),
        ),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: SegmentedButton.styleFrom(shape: RoundedRectangleBorder(borderRadius: radius)),
      ),
      dialogTheme: DialogThemeData(shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
      snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
      tooltipTheme: const TooltipThemeData(waitDuration: Duration(milliseconds: 400)),
    );
  }
}
