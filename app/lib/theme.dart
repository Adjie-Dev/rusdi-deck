import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

/// Warna yang bisa diganti pengguna dari halaman Pengaturan.
const colorNames = {
  'accent': 'Warna utama',
  'background': 'Latar',
  'panel': 'Panel dan widget polos',
  'card': 'Tombol biasa dan jalur meter',
  'border': 'Garis',
  'text': 'Tulisan',
  'muted': 'Tulisan redup',
  'faint': 'Tulisan paling redup',
  'danger': 'Hapus dan bahaya',
};

@immutable
class AppColors extends ThemeExtension<AppColors> {
  const AppColors._(this.dark, this._all);

  final bool dark;
  final Map<String, Color> _all;

  static const night = AppColors._(true, {
    'accent': Color(0xFF2196F3),
    'background': Color(0xFF121212),
    'panel': Color(0xFF1A1A1A),
    'card': Color(0xFF242424),
    'border': Color(0xFF333333),
    'text': Color(0xFFFFFFFF),
    'muted': Color(0xFFA0A0A0),
    'faint': Color(0xFF666666),
    'danger': Color(0xFFEF4444),
  });

  static const day = AppColors._(false, {
    'accent': Color(0xFF2196F3),
    'background': Color(0xFFFFFFFF),
    'panel': Color(0xFFF5F5F5),
    'card': Color(0xFFEBEBEB),
    'border': Color(0xFFE0E0E0),
    'text': Color(0xFF121212),
    'muted': Color(0xFF666666),
    'faint': Color(0xFF999999),
    'danger': Color(0xFFDC2626),
  });

  Color operator [](String name) => _all[name]!;

  Color get accent => _all['accent']!;
  Color get background => _all['background']!;
  Color get panel => _all['panel']!;
  Color get card => _all['card']!;
  Color get border => _all['border']!;
  Color get text => _all['text']!;
  Color get muted => _all['muted']!;
  Color get faint => _all['faint']!;
  Color get danger => _all['danger']!;

  // Turunan, supaya ikut berubah saat pengguna mengganti warna di atas.
  Color get accentSoft => accent.withValues(alpha: 0.15);
  Color get accentPressed => Color.lerp(accent, Colors.black, 0.25)!;
  Color get onAccent => inkOn(accent);
  Color get hover => text.withValues(alpha: 0.05);
  Color get elevated => dark ? Color.lerp(card, text, 0.03)! : background;
  Color get borderLight => Color.lerp(border, text, 0.07)!;

  Color get success => dark ? const Color(0xFF22C55E) : const Color(0xFF16A34A);
  Color get warning => dark ? const Color(0xFFF59E0B) : const Color(0xFFD97706);

  AppColors merge(Map<String, dynamic> changes) => AppColors._(dark, {
        for (final e in _all.entries) e.key: parseColor(changes[e.key]) ?? e.value,
      });

  @override
  AppColors copyWith() => this;

  @override
  AppColors lerp(AppColors? other, double t) => other == null || t < 0.5 ? this : other;
}

/// Tema pilihan pengguna: `{mode, dark: {accent: '#...'}, light: {...}}`.
AppColors colorsFor(Map<String, dynamic> look, Brightness system) {
  final dark = switch (look['mode']) {
    'dark' => true,
    'light' => false,
    _ => system == Brightness.dark,
  };
  final changes = look[dark ? 'dark' : 'light'];
  return (dark ? AppColors.night : AppColors.day)
      .merge(changes is Map ? changes.cast<String, dynamic>() : const {});
}

extension ColorsOf on BuildContext {
  AppColors get colors => Theme.of(this).extension<AppColors>() ?? AppColors.night;
}

/// Pilihan cepat untuk warna tombol.
const swatches = [
  Color(0xFFEF4444),
  Color(0xFFF59E0B),
  Color(0xFFEAB308),
  Color(0xFF22C55E),
  Color(0xFF0F766E),
  Color(0xFF2196F3),
  Color(0xFF3B82F6),
  Color(0xFF8B5CF6),
  Color(0xFFEC4899),
  Color(0xFF475569),
  Color(0xFF1A1A1A),
  Color(0xFFF5F5F5),
];

/// Putih selama masih terbaca, selain itu hitam.
Color inkOn(Color background) =>
    1.05 / (background.computeLuminance() + 0.05) >= 2.8 ? Colors.white : const Color(0xFF121212);

/// Isian yang berisi warna, dan boleh memakai warna bernama seperti `$utama`.
const colorKeys = {'color', 'textColor', 'fill', 'border', 'iconColor', 'background'};

/// Mengganti warna bernama dengan warnanya. Yang namanya sudah dihapus kembali ke bawaan.
T withColors<T>(T value, Map<String, dynamic> colors) {
  Object? visit(Object? value) => switch (value) {
        final List list => [for (final item in list) visit(item)],
        final Map map => <String, dynamic>{
            for (final MapEntry(:key, :value) in map.entries)
              key as String: colorKeys.contains(key) && value is String && value.startsWith(r'$')
                  ? colors[value.substring(1)]
                  : visit(value),
          },
        _ => value,
      };
  return visit(value) as T;
}

Color? parseColor(Object? hex) {
  if (hex is! String || hex.length != 7 || hex[0] != '#') return null;
  final value = int.tryParse(hex.substring(1), radix: 16);
  return value == null ? null : Color(0xFF000000 | value);
}

String colorHex(Color color) =>
    '#${(color.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';

final bool onPhone = defaultTargetPlatform == TargetPlatform.android;

/// Huruf bawaan sistem: Segoe UI di Windows, Roboto di Android.
final String? systemFont = onPhone ? null : 'Segoe UI';
const monoFont = 'Consolas';

/// Segoe UI tidak punya tebal 500, jadi di Windows yang dipakai 600.
final FontWeight medium = onPhone ? FontWeight.w500 : FontWeight.w600;

/// Ukuran huruf. Tidak ada ukuran lain di luar lima ini pada aplikasi PC.
abstract final class TextSize {
  static const small = 12.0;
  static const base = 13.0;
  static const subtitle = 14.0;
  static const heading = 17.0;
  static const title = 21.0;
}

abstract final class Corner {
  static const small = 5.0;
  static const medium = 6.0;
  static const large = 10.0;
  static const dialog = 13.0;
}

/// Tinggi tombol dan isian.
const controlHeight = 38.0;
const compactHeight = 26.0;

ThemeData appTheme(AppColors c) {
  final flat = RoundedRectangleBorder(borderRadius: BorderRadius.circular(Corner.medium));
  final height = onPhone ? 44.0 : controlHeight;
  final label = TextStyle(
    fontFamily: systemFont,
    fontSize: onPhone ? 15 : TextSize.base,
    fontWeight: medium,
    height: 1.25,
    letterSpacing: 0,
  );
  OutlineInputBorder edge(Color color) => OutlineInputBorder(
        borderRadius: BorderRadius.circular(Corner.medium),
        borderSide: BorderSide(color: color),
      );
  WidgetStateProperty<Color?> tint(Color rest, Color near) => WidgetStateProperty.resolveWith(
      (s) => s.contains(WidgetState.hovered) || s.contains(WidgetState.pressed) ? near : rest);
  ButtonStyle button({
    required WidgetStateProperty<Color?> fill,
    required WidgetStateProperty<Color?> ink,
    WidgetStateProperty<BorderSide?>? side,
  }) =>
      ButtonStyle(
        backgroundColor: fill,
        foregroundColor: ink,
        iconColor: ink,
        side: side,
        overlayColor: const WidgetStatePropertyAll(Colors.transparent),
        elevation: const WidgetStatePropertyAll(0),
        shape: WidgetStatePropertyAll(flat),
        textStyle: WidgetStatePropertyAll(label),
        iconSize: WidgetStatePropertyAll(onPhone ? 20 : 16),
        minimumSize: WidgetStatePropertyAll(Size(0, height)),
        padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 18)),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        visualDensity: VisualDensity.standard,
      );
  final body = TextStyle(
    fontFamily: systemFont,
    fontSize: onPhone ? 16 : TextSize.base,
    height: onPhone ? 1.35 : 1.5,
    letterSpacing: 0,
    color: c.text,
  );
  return ThemeData(
    brightness: c.dark ? Brightness.dark : Brightness.light,
    fontFamily: systemFont,
    // Bawaannya di Windows lebih rapat, sehingga kotak isian jadi lebih pendek dari tombolnya.
    visualDensity: VisualDensity.standard,
    extensions: [c],
    scaffoldBackgroundColor: c.background,
    splashFactory: onPhone ? null : NoSplash.splashFactory,
    hoverColor: c.hover,
    focusColor: c.accentSoft,
    highlightColor: onPhone ? null : Colors.transparent,
    colorScheme: ColorScheme.fromSeed(
      seedColor: c.accent,
      brightness: c.dark ? Brightness.dark : Brightness.light,
    ).copyWith(
      primary: c.accent,
      onPrimary: c.onAccent,
      surface: c.background,
      onSurface: c.text,
      onSurfaceVariant: c.muted,
      outline: c.border,
      outlineVariant: c.border,
      error: c.danger,
    ),
    textTheme: TextTheme(
      bodyLarge: body,
      bodyMedium: body,
      bodySmall: body.copyWith(fontSize: onPhone ? 14 : TextSize.small, color: c.muted),
      titleLarge: body.copyWith(
          fontSize: onPhone ? 19 : TextSize.heading, fontWeight: FontWeight.w600, height: 1.25),
      titleMedium: body.copyWith(fontWeight: medium),
      labelLarge: label.copyWith(color: c.text),
    ),
    iconTheme: IconThemeData(color: c.muted, size: onPhone ? 22 : 16),
    dividerTheme: DividerThemeData(color: c.border, thickness: 1, space: 1),
    filledButtonTheme: FilledButtonThemeData(
      style: button(
        fill: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.disabled)
            ? c.accent.withValues(alpha: 0.5)
            : s.contains(WidgetState.hovered)
                ? c.accentPressed
                : c.accent),
        ink: WidgetStateProperty.resolveWith((s) =>
            s.contains(WidgetState.disabled) ? c.onAccent.withValues(alpha: 0.6) : c.onAccent),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: button(
        fill: tint(c.card, c.elevated),
        ink: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.disabled)
            ? c.faint
            : s.contains(WidgetState.hovered)
                ? c.text
                : c.muted),
        side: WidgetStateProperty.resolveWith((s) => BorderSide(
            color: s.contains(WidgetState.focused)
                ? c.accent
                : s.contains(WidgetState.hovered)
                    ? c.borderLight
                    : c.border)),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: button(fill: tint(Colors.transparent, c.card), ink: tint(c.muted, c.text)),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: ButtonStyle(
        shape: WidgetStatePropertyAll(flat),
        iconSize: WidgetStatePropertyAll(onPhone ? 24 : 16),
        foregroundColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.disabled)
            ? c.faint.withValues(alpha: 0.6)
            : s.contains(WidgetState.hovered)
                ? c.text
                : c.muted),
        backgroundColor: tint(Colors.transparent, onPhone ? Colors.transparent : c.card),
        overlayColor: onPhone ? null : const WidgetStatePropertyAll(Colors.transparent),
        padding: const WidgetStatePropertyAll(EdgeInsets.zero),
        minimumSize: WidgetStatePropertyAll(Size.square(onPhone ? 44 : compactHeight)),
        tapTargetSize:
            onPhone ? MaterialTapTargetSize.padded : MaterialTapTargetSize.shrinkWrap,
        visualDensity: VisualDensity.standard,
      ),
    ),
    inputDecorationTheme: InputDecorationThemeData(
      isDense: true,
      filled: true,
      fillColor: c.background,
      hoverColor: Colors.transparent,
      hintStyle: body.copyWith(color: c.faint, height: 1.25),
      contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: onPhone ? 14 : 11),
      constraints: BoxConstraints(minHeight: height),
      prefixIconColor: c.faint,
      suffixIconColor: c.faint,
      enabledBorder: edge(c.border),
      focusedBorder: edge(c.accent),
      border: edge(c.border),
    ),
    // Bulatan sakelar yang mati bawaannya sewarna garis, jadi nyaris tidak terlihat.
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ||
              s.contains(WidgetState.disabled)
          ? null
          : c.muted),
    ),
    sliderTheme: SliderThemeData(
      trackHeight: 4,
      activeTrackColor: c.accent,
      inactiveTrackColor: c.card,
      thumbColor: c.accent,
      overlayShape: SliderComponentShape.noOverlay,
      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7, elevation: 0, pressedElevation: 0),
    ),
    listTileTheme: ListTileThemeData(
      iconColor: c.muted,
      titleTextStyle: body.copyWith(fontWeight: medium),
      subtitleTextStyle: body.copyWith(fontSize: onPhone ? 14.5 : TextSize.small, color: c.muted),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: c.elevated,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      titleTextStyle: body.copyWith(
          fontSize: onPhone ? 19 : TextSize.heading, fontWeight: FontWeight.w600, height: 1.25),
      contentTextStyle: body,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Corner.dialog),
        side: BorderSide(color: c.border),
      ),
    ),
    menuTheme: MenuThemeData(style: _menu(c)),
    menuButtonTheme: MenuButtonThemeData(
      style: ButtonStyle(
        foregroundColor: WidgetStatePropertyAll(c.text),
        iconColor: WidgetStatePropertyAll(c.muted),
        overlayColor: WidgetStateProperty.resolveWith((s) =>
            s.contains(WidgetState.hovered) || s.contains(WidgetState.focused)
                ? c.hover
                : Colors.transparent),
        textStyle: WidgetStatePropertyAll(label.copyWith(fontWeight: FontWeight.w400)),
        iconSize: const WidgetStatePropertyAll(16),
        minimumSize: const WidgetStatePropertyAll(Size(0, 32)),
        padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 10)),
        shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(Corner.small))),
        visualDensity: VisualDensity.standard,
      ),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: c.panel,
      surfaceTintColor: Colors.transparent,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      width: onPhone ? null : 420,
      elevation: 0,
      backgroundColor: c.elevated,
      contentTextStyle: body,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Corner.large),
        side: BorderSide(color: c.borderLight),
      ),
    ),
    tooltipTheme: TooltipThemeData(
      waitDuration: const Duration(milliseconds: 500),
      textStyle: TextStyle(fontFamily: systemFont, fontSize: TextSize.small, color: c.text),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: c.elevated,
        borderRadius: BorderRadius.circular(Corner.medium),
        border: Border.all(color: c.borderLight),
      ),
    ),
    scrollbarTheme: ScrollbarThemeData(
      thickness: const WidgetStatePropertyAll(6),
      radius: const Radius.circular(3),
      thumbColor: WidgetStatePropertyAll(c.borderLight),
    ),
  );
}

MenuStyle _menu(AppColors c) => MenuStyle(
      backgroundColor: WidgetStatePropertyAll(c.elevated),
      surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
      elevation: const WidgetStatePropertyAll(8),
      shadowColor: const WidgetStatePropertyAll(Color(0x66000000)),
      padding: const WidgetStatePropertyAll(EdgeInsets.all(3)),
      side: WidgetStatePropertyAll(BorderSide(color: c.borderLight)),
      shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(Corner.medium))),
      visualDensity: VisualDensity.standard,
    );
