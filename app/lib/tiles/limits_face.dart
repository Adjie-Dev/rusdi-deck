import 'dart:math';

import 'package:flutter/material.dart';

import 'gauges.dart';
import 'template.dart';
import 'tile_face.dart';

const limitSources = {'claude': 'Claude', 'codex': 'Codex'};

/// Batas warna kalau pengguna belum mengisinya sendiri.
const limitWarn = 70.0;
const limitFull = 90.0;

const _days = ['Sen', 'Sel', 'Rab', 'Kam', 'Jum', 'Sab', 'Min'];

DateTime _clock(num seconds) => DateTime.fromMillisecondsSinceEpoch((seconds * 1000).round());

String _hour(DateTime at) =>
    '${at.hour.toString().padLeft(2, '0')}.${at.minute.toString().padLeft(2, '0')}';

/// Jam saja kalau dalam 20 jam ke depan, selebihnya diawali nama hari.
String resetTime(num? seconds, DateTime now) {
  if (seconds == null) return '';
  final at = _clock(seconds);
  return at.difference(now).inHours < 20 ? _hour(at) : '${_days[at.weekday - 1]} ${_hour(at)}';
}

/// Pemakaian limit Claude Code dan Codex. Diketuk berarti minta angka baru.
class LimitsFace extends StatelessWidget {
  const LimitsFace(this.paint, {super.key, this.data});

  final FacePaint paint;
  final Map<String, dynamic>? data;

  @override
  Widget build(BuildContext context) {
    final only = paint.props['source'];
    final sources = [for (final s in limitSources.keys) if (only == null || only == s) s];
    return Padding(
      padding: EdgeInsets.all(paint.inset),
      child: LayoutBuilder(
        builder: (context, box) {
          final beside = sources.length > 1 && box.maxWidth > box.maxHeight * 1.3;
          final gap = beside ? 24.0 : 12.0;
          return Flex(
            direction: beside ? Axis.horizontal : Axis.vertical,
            children: [
              for (final (i, source) in sources.indexed) ...[
                if (i > 0) SizedBox.square(dimension: gap),
                Expanded(
                  child: _Source(
                    paint: paint,
                    name: limitSources[source]!,
                    data: (data?[source] as Map?)?.cast<String, dynamic>() ?? const {},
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

class _Source extends StatelessWidget {
  const _Source({required this.paint, required this.name, required this.data});

  final FacePaint paint;
  final String name;
  final Map<String, dynamic> data;

  Color _colorFor(double used) {
    final full = asNumber(paint.props['full']) ?? limitFull;
    final warn = asNumber(paint.props['warn']) ?? limitWarn;
    if (used >= full) return paint.colors.danger;
    return used >= warn ? paint.colors.warning : paint.fill;
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, box) {
          final k = min(box.maxWidth / 100, box.maxHeight / 92).clamp(0.6, 1.7);
          final roomy = box.maxWidth > 150 * k;
          final windows = [
            for (final (key, title) in const [('five', '5 jam'), ('week', '7 hari')])
              if (data[key] case final Map w) (title, w.cast<String, dynamic>()),
          ];
          final problem = data['problem'] as String?;
          final at = data['at'] as num?;
          final (status, ink) = switch (data) {
            {'busy': true} => ('mengambil', paint.faint),
            _ when problem != null && at != null => (
                'gagal, ${_hour(_clock(at))}',
                paint.colors.danger,
              ),
            _ => (at == null ? '' : _hour(_clock(at)), paint.faint),
          };
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(child: faceText(name, faceStyle(paint.ink, 13 * k, FontWeight.w700))),
                  faceText(status, faceStyle(ink, 9.5 * k, FontWeight.w500)),
                ],
              ),
              Expanded(
                child: windows.isEmpty
                    ? _empty(problem, k)
                    : paint.props['style'] == 'ring'
                        ? _rings(windows, k)
                        : _bars(windows, k, roomy),
              ),
            ],
          );
        },
      );

  Widget _empty(String? problem, double k) => Center(
        child: Text(
          problem ?? 'Mengambil angka…',
          textAlign: TextAlign.center,
          textScaler: TextScaler.noScaling,
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
          style: faceStyle(paint.soft, 11 * k, FontWeight.w500, height: 1.3),
        ),
      );

  String _reset(Map<String, dynamic> window) => window['over'] == true
      ? 'sudah reset'
      : resetTime(window['resets'] as num?, DateTime.now());

  Widget _bars(List<(String, Map<String, dynamic>)> windows, double k, bool roomy) => Column(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          for (final (title, window) in windows)
            Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    Expanded(
                      child: Text.rich(
                        TextSpan(
                          text: '$title  ',
                          children: [
                            TextSpan(
                              text: roomy && window['over'] != true && window['resets'] != null
                                  ? 'reset ${_reset(window)}'
                                  : _reset(window),
                              style: faceStyle(paint.faint, 9 * k, FontWeight.w400),
                            ),
                          ],
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textScaler: TextScaler.noScaling,
                        style: faceStyle(paint.soft, 10.5 * k, FontWeight.w500),
                      ),
                    ),
                    faceText('${(window['used'] as num).round()}%',
                        faceStyle(paint.ink, 12 * k, FontWeight.w700)),
                  ],
                ),
                SizedBox(height: 3 * k),
                _Bar(
                  part: (window['used'] as num) / 100,
                  thick: 6 * k,
                  fill: _colorFor((window['used'] as num).toDouble()),
                  rest: paint.track,
                ),
              ],
            ),
        ],
      );

  Widget _rings(List<(String, Map<String, dynamic>)> windows, double k) => Row(
        children: [
          for (final (title, window) in windows)
            Expanded(
              child: Column(
                children: [
                  Expanded(
                    child: Padding(
                      padding: EdgeInsets.all(4 * k),
                      child: Center(
                        child: AspectRatio(
                          aspectRatio: 1,
                          child: LayoutBuilder(
                            builder: (context, ring) => CustomPaint(
                              painter: RingPainter(
                                part: ((window['used'] as num) / 100).clamp(0.0, 1.0),
                                fill: _colorFor((window['used'] as num).toDouble()),
                                rest: paint.track,
                                thick: ring.maxWidth * 0.12,
                              ),
                              child: Center(
                                child: faceText(
                                  '${(window['used'] as num).round()}%',
                                  faceStyle(paint.ink, ring.maxWidth * 0.26, FontWeight.w700),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  faceText(title, faceStyle(paint.soft, 10 * k, FontWeight.w600)),
                  faceText(_reset(window), faceStyle(paint.faint, 9 * k, FontWeight.w400)),
                ],
              ),
            ),
        ],
      );
}

class _Bar extends StatelessWidget {
  const _Bar({required this.part, required this.thick, required this.fill, required this.rest});

  final double part;
  final double thick;
  final Color fill;
  final Color rest;

  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(thick / 2),
        child: SizedBox(
          height: thick,
          child: ColoredBox(
            color: rest,
            child: FractionallySizedBox(
              alignment: Alignment.centerLeft,
              widthFactor: part.clamp(0.0, 1.0),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: fill,
                  borderRadius: BorderRadius.circular(thick / 2),
                ),
              ),
            ),
          ),
        ),
      );
}
