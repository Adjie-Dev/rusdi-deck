import 'dart:math';

import 'package:flutter/material.dart';

import '../theme.dart';
import 'template.dart';
import 'tile_face.dart';

/// Meter yang ditampilkan sebuah widget. Susunan lama hanya punya satu nilai di `var`.
List<Map<String, dynamic>> gaugesOf(Map<String, dynamic> props) => switch (props['gauges']) {
      final List list when list.isNotEmpty => [
          for (final g in list) (g as Map).cast<String, dynamic>(),
        ],
      _ => [
          {
            'var': props['var'],
            'label': props['label'] ?? '',
            'icon': props['icon'] ?? gaugeIcons[props['var']],
          },
        ],
    };

const gaugeIcons = {'cpu': 'cpu', 'ram': 'ram', 'gpu': 'gpu', 'volume': 'volume_up'};

/// Pembagian baris dan kolom yang membuat lingkarannya paling besar, beserta skalanya.
({int cols, int rows, double scale}) gaugeLayout(int count, double aspect) {
  // Tiap meter butuh ruang 1,45 kali lebar lingkarannya karena ada angka dan nama di bawah.
  const tall = 1.45;
  double size(int cols, double aspect) {
    final rows = (count / cols).ceil();
    return min(aspect / cols, 1 / (tall * rows));
  }

  int best(double aspect) => [for (var n = 1; n <= count; n++) n]
      .reduce((a, b) => size(b, aspect) > size(a, aspect) ? b : a);

  final cols = best(aspect);
  // Skala diambil dari bentuk khas terdekat, supaya ukurannya tidak berubah sedikit-sedikit.
  final from = _span(count, cols, best, aspect);
  final typical = const [0.27, 0.42, 1.0, 2.35, 3.7]
      .where((a) => a >= from.$1 && a <= from.$2)
      .fold<double?>(null, (a, b) => a == null || log(b).abs() < log(a).abs() ? b : a);
  final a = typical ?? sqrt(from.$1 * from.$2);
  final rows = (count / cols).ceil();
  return (cols: cols, rows: rows, scale: min(max(a, 1) / cols, max(1 / a, 1) / (tall * rows)));
}

/// Rentang bentuk widget yang menghasilkan jumlah kolom yang sama.
(double, double) _span(int count, int cols, int Function(double) best, double aspect) {
  if (count == 1) return (0.2, 8);
  var from = aspect, to = aspect;
  while (from > 0.2 && best(from - 0.01) == cols) {
    from -= 0.01;
  }
  while (to < 8 && best(to + 0.01) == cols) {
    to += 0.01;
  }
  return (from, to);
}

class GaugesFace extends StatelessWidget {
  const GaugesFace(this.paint, {super.key});

  final FacePaint paint;

  @override
  Widget build(BuildContext context) {
    final gauges = gaugesOf(paint.props);
    final title = paint.props['gauges'] == null ? '' : paint.text('label');
    return Padding(
      padding: EdgeInsets.all(paint.inset),
      child: LayoutBuilder(
        builder: (context, box) {
          final basis = min(box.maxWidth, box.maxHeight) + paint.inset * 2;
          final plan = gaugeLayout(gauges.length, box.maxWidth / box.maxHeight);
          final scale = plan.scale * 0.8 * (title.isEmpty ? 1 : 0.85) * basis;
          final gap = scale * 0.12;
          return Column(
            children: [
              if (title.isNotEmpty)
                Padding(
                  padding: EdgeInsets.only(bottom: gap),
                  child: faceText(
                      title, faceStyle(paint.ink, min(basis * 0.11, 13), FontWeight.w600)),
                ),
              for (var row = 0; row < plan.rows; row++) ...[
                if (row > 0) SizedBox(height: gap),
                Expanded(
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      for (var i = row * plan.cols; i < (row + 1) * plan.cols; i++) ...[
                        if (i > row * plan.cols) SizedBox(width: gap),
                        Expanded(
                          child: i < gauges.length
                              ? _Gauge(gauge: gauges[i], paint: paint, scale: scale)
                              : const SizedBox(),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}

class _Gauge extends StatelessWidget {
  const _Gauge({required this.gauge, required this.paint, required this.scale});

  final Map<String, dynamic> gauge;
  final FacePaint paint;

  /// Satuan ukuran di dalam satu meter.
  final double scale;

  @override
  Widget build(BuildContext context) {
    final value = asNumber(paint.vars[gauge['var']]);
    final lowest = (gauge['min'] as num? ?? 0).toDouble();
    final highest = (gauge['max'] as num? ?? 100).toDouble();
    final part = value == null || highest <= lowest
        ? 0.0
        : ((value - lowest) / (highest - lowest)).clamp(0.0, 1.0);
    final unit = gauge['unit'] as String? ?? '%';
    final name = fillTemplate(gauge['label'] as String? ?? '', paint.vars);
    return Column(
      children: [
        Expanded(
          child: Center(
            child: AspectRatio(
              aspectRatio: 1,
              child: LayoutBuilder(
                builder: (context, ring) => CustomPaint(
                  painter: RingPainter(
                    part: part,
                    fill: _colorFor(value),
                    rest: paint.track,
                    thick: min(scale * 0.11, ring.maxWidth * 0.16),
                    arc: paint.props['arc'] == true,
                  ),
                  child: Center(
                    child: paint.icon(
                      gauge['icon'],
                      size: min(scale * 0.36, ring.maxWidth * 0.36),
                      color: paint.ink == paint.colors.text
                          ? const Color(0xFF8E8E93)
                          : paint.soft,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              faceText(value == null ? '–' : '${value.round()}',
                  faceStyle(paint.ink, min(scale * 0.25, 17), FontWeight.w600, height: 1)
                      .copyWith(fontFeatures: const [])),
              SizedBox(width: scale * 0.01),
              faceText(unit,
                  faceStyle(paint.soft, min(scale * 0.17, 12), FontWeight.w600, height: 1)),
            ],
          ),
        ),
        if (name.isNotEmpty)
          faceText(
              name, faceStyle(paint.faint, min(scale * 0.2, 12), FontWeight.w400, height: 1)),
      ],
    );
  }

  /// Warna bisa berganti saat nilainya melewati batas yang diisi pengguna.
  Color _colorFor(double? value) {
    final limit = asNumber(gauge['warn']);
    if (value != null && limit != null && value >= limit) return paint.colors.danger;
    return zoneColor(gauge['zones'], value) ?? parseColor(gauge['fill']) ?? paint.fill;
  }
}

class RingPainter extends CustomPainter {
  RingPainter({
    required this.part,
    required this.fill,
    required this.rest,
    required this.thick,
    this.arc = false,
  });

  final double part;
  final Color fill;
  final Color rest;
  final double thick;

  /// Busur terbuka di bawah, bukan lingkaran penuh.
  final bool arc;

  @override
  void paint(Canvas canvas, Size size) {
    final box = (Offset.zero & size).deflate(thick / 2);
    final from = arc ? pi * 0.75 : -pi / 2;
    final sweep = arc ? pi * 1.5 : pi * 2;
    final brush = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = thick;
    canvas.drawArc(box, from, sweep, false, brush..color = rest);
    if (part > 0) canvas.drawArc(box, from, sweep * part, false, brush..color = fill);
  }

  @override
  bool shouldRepaint(RingPainter old) =>
      old.part != part ||
      old.fill != fill ||
      old.rest != rest ||
      old.thick != thick ||
      old.arc != arc;
}
