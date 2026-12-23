import 'dart:ui';

import '../theme.dart';

/// Mengganti `{{nama}}` dengan nilai yang dikirim PC. Yang belum ada tampil sebagai garis.
String fillTemplate(String text, Map<String, dynamic> vars) => text.replaceAllMapped(
      RegExp(r'\{\{\s*([^{}]+?)\s*\}\}'),
      (match) => plain(vars[match[1]]),
    );

String plain(Object? value) => switch (value) {
      null => '–',
      true => 'ya',
      false => 'tidak',
      _ => '$value',
    };

double? asNumber(Object? value) => switch (value) {
      num n => n.toDouble(),
      String s => double.tryParse(s.trim()),
      _ => null,
    };

/// Warna menurut nilai, misalnya merah mulai dari 90. Batas tertinggi yang terlewati menang.
Color? zoneColor(Object? zones, double? value) {
  if (zones is! List || value == null) return null;
  ({double from, Color color})? best;
  for (final zone in zones) {
    final from = asNumber((zone as Map)['from']);
    final color = parseColor(zone['color']);
    if (from == null || color == null || value < from) continue;
    if (best == null || from >= best.from) best = (from: from, color: color);
  }
  return best?.color;
}

/// Aturannya sama dengan `compare` di PC.
bool holds(Object? actual, String how, Object? wanted) {
  final a = asNumber(actual);
  final b = asNumber(wanted);
  final both = a != null && b != null;
  final same = both ? a == b : '$actual' == '$wanted';
  return switch (how) {
    'equal' => actual != null && same,
    'different' => actual != null && !same,
    'above' => both && a > b,
    'below' => both && a < b,
    'contains' => actual != null && plain(actual).contains('$wanted'),
    _ => false,
  };
}
