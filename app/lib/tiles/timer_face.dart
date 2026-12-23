import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../lucide.dart';
import 'face_touch.dart';
import 'feeds.dart';
import 'tile_button.dart';
import 'tile_face.dart';

/// Lama hitung mundur kalau belum diatur, dalam detik.
const usualTimer = 300;

/// Hitung mundur, atau stopwatch kalau gayanya `up`. Yang menghitung PC, di sini hanya ditampilkan.
class TimerFace extends StatefulWidget {
  const TimerFace(this.paint, {super.key, required this.tile, this.feeds, this.actions});

  final FacePaint paint;
  final String tile;
  final Feeds? feeds;

  /// Kosong berarti hanya pratinjau.
  final TileActions? actions;

  @override
  State<TimerFace> createState() => _TimerFaceState();
}

/// Keadaan hitungan pada satu saat. Semuanya dalam milidetik.
class _Now {
  _Now(Map<String, dynamic> run, Map<String, dynamic> props, int clock)
      : up = props['style'] == 'up',
        running = run['since'] != null,
        over = run['over'] == true,
        laps = [...?(run['laps'] as List?)?.cast<num>()],
        total = ((props['seconds'] as num? ?? usualTimer) * 1000).round() + (run['extra'] as num? ?? 0).round(),
        spent = (run['spent'] as num? ?? 0).round() +
            (run['since'] == null ? 0 : max(0, clock - (run['since'] as num).round()));

  final bool up;
  final bool running;
  final bool over;
  final List<num> laps;
  final int total;
  final int spent;

  int get left => max(0, total - spent);
  bool get fresh => !running && !over && spent == 0;
  double get part => total <= 0 ? 0 : (left / total).clamp(0.0, 1.0);

  String get text => up ? stopwatchText(spent) : countdownText(left);

  /// Berapa lama lagi tulisannya berubah.
  Duration get next => Duration(milliseconds: up ? 100 - spent % 100 : max(20, (left - 1) % 1000 + 1));
}

String _two(int n) => '$n'.padLeft(2, '0');

String _clock(int seconds) {
  final (h, m, s) = (seconds ~/ 3600, seconds ~/ 60 % 60, seconds % 60);
  return h > 0 ? '$h:${_two(m)}:${_two(s)}' : '$m:${_two(s)}';
}

/// Detik terakhir tetap terbaca 1 sampai benar-benar habis.
String countdownText(int ms) => _clock((ms / 1000).ceil());

String stopwatchText(int ms) =>
    ms < 3600000 ? '${_clock(ms ~/ 1000)},${ms ~/ 100 % 10}' : _clock(ms ~/ 1000);

class _TimerFaceState extends State<TimerFace> {
  Timer? _tick;
  bool? _wasOver;

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  void _do(String what, [int by = 0]) {
    if (vibrates) HapticFeedback.lightImpact();
    widget.actions?.timer(widget.tile, what, by);
  }

  void _watch(_Now now) {
    _tick?.cancel();
    _tick = now.running ? Timer(now.next, () => setState(() {})) : null;
    if (now.over && _wasOver == false && vibrates && widget.actions != null) HapticFeedback.vibrate();
    _wasOver = now.over;
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
        ignoring: widget.actions == null,
        child: ListenableBuilder(
          listenable: Listenable.merge([widget.feeds]),
          builder: (context, _) {
            final run = (widget.feeds?['timer']?[widget.tile] as Map?)?.cast<String, dynamic>();
            final now = _Now(run ?? const {}, widget.paint.props,
                widget.feeds?.now ?? DateTime.now().millisecondsSinceEpoch);
            _watch(now);
            final paint = now.over ? _loud(widget.paint) : widget.paint;
            return ColoredBox(
              color: now.over ? widget.paint.colors.danger : Colors.transparent,
              child: Padding(
                padding: EdgeInsets.all(paint.inset),
                child: LayoutBuilder(
                  builder: (context, box) => box.maxWidth < 160 && box.maxHeight < 160
                      ? _square(paint, now)
                      : _wide(paint, now, box.biggest),
                ),
              ),
            );
          },
        ),
      );

  /// Seluruh widget jadi merah, jadi tulisannya putih.
  static FacePaint _loud(FacePaint paint) => FacePaint(
        props: paint.props,
        vars: paint.vars,
        ink: Colors.white,
        fill: Colors.white,
        colors: paint.colors,
        inset: paint.inset,
        plain: false,
        assets: paint.assets,
        pixels: paint.pixels,
      );

  String _name(FacePaint paint, _Now now) {
    final name = paint.text('label');
    if (now.over) return name.isEmpty ? 'Waktunya habis' : name;
    return name.isEmpty ? (now.up ? 'Stopwatch' : 'Hitung mundur') : name;
  }

  static IconData _sign(_Now now) => now.over
      ? Lucide.check
      : now.running
          ? Lucide.pause
          : Lucide.play;

  /// Biru bawaan tidak terbaca di atas warna pilihan sendiri.
  static Color _fill(FacePaint paint) =>
      paint.plain || paint.props['fill'] != null ? paint.fill : paint.ink;

  static String _act(_Now now) => now.over
      ? 'Selesai'
      : now.running
          ? 'Jeda'
          : now.fresh
              ? 'Mulai'
              : 'Lanjutkan';

  /// Satu kotak: disentuh untuk mulai dan jeda, ditahan untuk mengulang.
  Widget _square(FacePaint paint, _Now now) {
    final time = FittedBox(
      fit: BoxFit.scaleDown,
      child: faceText(now.text, faceStyle(paint.ink, 24, FontWeight.w700)),
    );
    final own = paint.text('label');
    // Di dalam lingkaran hanya muat satu kata pendek.
    final name = faceText(now.up ? _name(paint, now) : (own.isEmpty ? _act(now) : own),
        faceStyle(paint.soft, 11, FontWeight.w500));
    final icon = Icon(_sign(now), size: 16, color: paint.soft);
    return FaceTouch(
      label: '${_act(now)} ${_name(paint, now)}, ${now.text}',
      onTap: () => _do('toggle'),
      onHold: () => _do('reset'),
      child: now.up
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Lucide.timer, size: 24, color: paint.ink),
                    const Spacer(),
                    icon,
                  ],
                ),
                const Spacer(),
                time,
                name,
              ],
            )
          : CustomPaint(
              size: Size.infinite,
              painter: _Ring(part: now.over ? 1 : now.part, fill: _fill(paint), rest: paint.track),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [time, const SizedBox(height: 1), now.fresh ? name : icon],
                ),
              ),
            ),
    );
  }

  Widget _wide(FacePaint paint, _Now now, Size size) {
    final tall = size.height >= 160;
    final time = Expanded(
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: tall ? Alignment.center : Alignment.centerLeft,
        child: faceText(now.text, faceStyle(paint.ink, tall ? 60 : 36, FontWeight.w700)),
      ),
    );
    final name = faceText(_name(paint, now), faceStyle(paint.soft, 12, FontWeight.w500));
    final keys = SizedBox(
      height: 42,
      child: Row(
        children: [
          Expanded(
            child: FaceKey(paint,
                label: '${_act(now)} ${_name(paint, now)}',
                icon: _sign(now),
                onTap: () => _do('toggle')),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: now.up
                ? FaceKey(paint, label: 'Catat putaran', icon: Lucide.flag, onTap: () => _do('lap'))
                : FaceKey(paint,
                    label: 'Tambah 1 menit', text: '+1 mnt', onTap: () => _do('add', 60000)),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: FaceKey(paint,
                label: 'Ulang dari awal', icon: Lucide.rotateCcw, onTap: () => _do('reset')),
          ),
        ],
      ),
    );
    if (!tall) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: Row(
              children: [
                time,
                const SizedBox(width: 8),
                ConstrainedBox(constraints: BoxConstraints(maxWidth: size.width * 0.4), child: name),
              ],
            ),
          ),
          const SizedBox(height: 6),
          keys,
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        name,
        time,
        if (now.up && now.laps.isNotEmpty)
          Expanded(child: _Laps(paint, now.laps))
        else if (!now.up)
          Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(3),
              child: LinearProgressIndicator(
                value: now.part,
                minHeight: 6,
                color: _fill(paint),
                backgroundColor: paint.track,
              ),
            ),
          ),
        keys,
      ],
    );
  }
}

/// Putaran terbaru di atas, dengan lamanya masing-masing.
class _Laps extends StatelessWidget {
  const _Laps(this.paint, this.laps);

  final FacePaint paint;
  final List<num> laps;

  @override
  Widget build(BuildContext context) => ListView(
        padding: const EdgeInsets.only(bottom: 8),
        children: [
          for (var i = laps.length - 1; i >= 0; i--)
            SizedBox(
              height: 22,
              child: Row(
                children: [
                  Expanded(
                    child: faceText('Putaran ${i + 1}', faceStyle(paint.soft, 12, FontWeight.w500)),
                  ),
                  faceText(stopwatchText((laps[i] - (i == 0 ? 0 : laps[i - 1])).round()),
                      faceStyle(paint.ink, 13, FontWeight.w600)),
                ],
              ),
            ),
        ],
      );
}

class _Ring extends CustomPainter {
  _Ring({required this.part, required this.fill, required this.rest});

  final double part;
  final Color fill;
  final Color rest;

  @override
  void paint(Canvas canvas, Size size) {
    const thick = 7.0;
    final box = Rect.fromCircle(
        center: size.center(Offset.zero), radius: (size.shortestSide - thick) / 2);
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = thick
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(box, 0, 2 * pi, false, line..color = rest);
    if (part > 0) canvas.drawArc(box, -pi / 2, 2 * pi * part, false, line..color = fill);
  }

  @override
  bool shouldRepaint(_Ring old) => old.part != part || old.fill != fill || old.rest != rest;
}
