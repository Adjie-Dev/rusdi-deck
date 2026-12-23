import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';

import '../model/deck.dart';
import '../theme.dart';
import 'agenda_face.dart';
import 'assets.dart';
import 'chat_face.dart';
import 'discord_face.dart';
import 'feeds.dart';
import 'fit_text.dart';
import 'gauges.dart';
import 'icon_catalog.dart';
import 'limits_face.dart';
import 'lyrics_face.dart';
import 'mixer_face.dart';
import 'music_face.dart';
import 'studio_face.dart';
import 'template.dart';
import 'tile_button.dart';
import 'timer_face.dart';
import 'todo_face.dart';
import 'weather_face.dart';

/// Rupa satu widget. Dipakai HP dan PC, jadi pratinjau selalu sama dengan hasilnya.
///
/// Isinya digambar pada kotak acuan 120 lalu diperbesar, supaya proporsinya tetap di layar apa pun.
class TileFace extends StatelessWidget {
  const TileFace({
    super.key,
    required this.tile,
    required this.cell,
    this.look = const GridLook(),
    this.vars = const {},
    this.playing = false,
    this.feeds,
    this.actions,
  });

  final Tile tile;

  /// Sisi satu kotak grid di layar.
  final double cell;
  final GridLook look;
  final Map<String, dynamic> vars;
  final bool playing;

  /// Isi widget yang dikirim PC, misalnya limit AI.
  final Feeds? feeds;

  /// Terisi kalau widget yang punya banyak bagian, seperti mixer, boleh disentuh.
  final TileActions? actions;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([feeds?.assets]),
        builder: (context, _) => _face(context),
      );

  Widget _face(BuildContext context) {
    final props = shownProps(tile.props, vars);
    final color = colorOf(tile, props, context.colors);
    final scale = cell / GridLook.reference;
    final radius = BorderRadius.circular(look.radius * scale);
    final edge = parseColor(props['border']);
    final edgeWidth = (props['borderWidth'] as num? ?? 3).toDouble() * scale;
    final paint = FacePaint(
      props: props,
      vars: vars,
      // Widget polos memakai warna tulisan tema, yang berwarna memilih hitam atau putih.
      ink: parseColor(props['textColor']) ??
          switch (props) {
            {'image': String _} => Colors.white,
            _ when parseColor(props['color']) == null && tile.kind != 'sound' =>
              context.colors.text,
            _ => inkOn(color),
          },
      fill: parseColor(props['fill']) ?? context.colors.accent,
      colors: context.colors,
      inset: look.inset,
      plain: color == context.colors.panel &&
          parseColor(props['textColor']) == null &&
          props['image'] == null,
      assets: feeds?.assets,
      pixels: MediaQuery.devicePixelRatioOf(context) * scale,
    );
    final picture = feeds?.assets.image(
      props['image'],
      side: max(tile.w, tile.h) * cell * MediaQuery.devicePixelRatioOf(context) * 1.4,
    );
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: color,
        image: picture == null ? null : wallpaper(picture, dim: (props['imageDim'] as num? ?? 0) / 100),
        borderRadius: radius,
        boxShadow: [
          if (look.shadow)
            BoxShadow(
              color: const Color(0x40000000),
              blurRadius: 5 * scale,
              offset: Offset(0, 2 * scale),
            ),
        ],
      ),
      foregroundDecoration: BoxDecoration(
        borderRadius: radius,
        border: playing
            ? Border.all(color: context.colors.accent, width: 5 * scale)
            : edge == null || edgeWidth <= 0
                ? null
                : Border.all(color: edge, width: edgeWidth),
      ),
      child: _Scaled(
        scale: scale,
        child: switch (tile.kind) {
          'slider' => _SliderFace(paint),
          'gauge' => GaugesFace(paint),
          'chart' => _ChartFace(paint),
          'clock' => _ClockFace(paint),
          'limits' => ListenableBuilder(
              listenable: Listenable.merge([feeds]),
              builder: (context, _) => LimitsFace(paint, data: feeds?['limits']),
            ),
          'mixer' => MixerFace(paint, feeds: feeds, actions: actions),
          'agenda' => AgendaFace(paint, feeds: feeds, actions: actions),
          'music' => MusicFace(paint, feeds: feeds, actions: actions),
          'lyrics' => LyricsFace(paint, feeds: feeds, actions: actions),
          'discord' => DiscordFace(paint, feeds: feeds, actions: actions),
          'studio' => StudioFace(paint, feeds: feeds, actions: actions),
          'chat' => ChatFace(paint, feeds: feeds),
          'timer' => TimerFace(paint, tile: tile.id, feeds: feeds, actions: actions),
          'todo' => TodoFace(paint, feeds: feeds, actions: actions),
          'weather' => ListenableBuilder(
              listenable: Listenable.merge([feeds]),
              builder: (context, _) => WeatherFace(paint, data: feeds?['weather']),
            ),
          _ => _KeyFace(paint),
        },
      ),
    );
  }

  static Color colorOf(Tile tile, Map<String, dynamic> props, AppColors colors) =>
      parseColor(props['color']) ??
      (tile.kind == 'sound' ? soundColor(tile.id.split(':').last) : colors.panel);
}

/// Warna dan gambar di belakang seluruh grid sebuah profil.
class Wallpaper extends StatelessWidget {
  const Wallpaper({super.key, required this.look, required this.assets, required this.child});

  final GridLook look;
  final Assets assets;
  final Widget child;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: assets,
        builder: (context, child) => DecoratedBox(
          decoration: BoxDecoration(
            color: look.background,
            image: switch (assets.image(look.image)) {
              final image? => wallpaper(image, dim: look.dim),
              null => null,
            },
          ),
          child: child,
        ),
        child: child,
      );
}

/// Gambar yang memenuhi tempatnya, digelapkan supaya tulisan di atasnya terbaca.
DecorationImage wallpaper(ImageProvider image, {double dim = 0}) => DecorationImage(
      image: image,
      fit: BoxFit.cover,
      colorFilter: dim <= 0
          ? null
          : ColorFilter.mode(Colors.black.withValues(alpha: dim), BlendMode.srcATop),
    );

/// Keadaan widget: tampilan berbeda yang dipakai saat syaratnya terpenuhi.
List<Map<String, dynamic>> statesOf(Map<String, dynamic> props) => switch (props) {
      {'states': final List states} => [for (final s in states) (s as Map).cast<String, dynamic>()],
      // Susunan lama hanya mengenal satu keadaan.
      {'when': final Map only} => [only.cast<String, dynamic>()],
      _ => const [],
    };

/// Bagian keadaan yang merupakan syarat, bukan tampilan.
const conditionKeys = {'var', 'is', 'value', 'name'};

Map<String, dynamic> withState(Map<String, dynamic> props, Map<String, dynamic> state) => {
      ...props,
      for (final e in state.entries)
        if (!conditionKeys.contains(e.key)) e.key: e.value,
    };

/// Keadaan pertama yang syaratnya terpenuhi menang, misalnya merah saat mic bisu.
Map<String, dynamic> shownProps(Map<String, dynamic> props, Map<String, dynamic> vars) {
  for (final state in statesOf(props)) {
    if (holds(vars[state['var']], state['is'] as String? ?? 'equal', state['value'])) {
      return withState(props, state);
    }
  }
  return props;
}

/// Dihitung dari nama berkas, jadi warna satu suara tidak berubah saat suara lain ditambah.
Color soundColor(String file) {
  final sum = file.codeUnits.fold(7, (hash, unit) => (hash * 31 + unit) & 0xFFFFFF);
  return swatches[sum % 10];
}

/// Yang dibutuhkan setiap gambar widget.
class FacePaint {
  const FacePaint({
    required this.props,
    required this.vars,
    required this.ink,
    required this.fill,
    required this.colors,
    required this.inset,
    this.plain = true,
    this.assets,
    this.pixels = 1,
  });

  final Map<String, dynamic> props;
  final Map<String, dynamic> vars;
  final Color ink;
  final Color fill;
  final AppColors colors;

  /// Tepi yang aman dari lengkung sudut.
  final double inset;

  /// Latarnya warna panel biasa, bukan warna pilihan sendiri.
  final bool plain;

  final Assets? assets;

  /// Titik layar untuk satu satuan gambar.
  final double pixels;

  Color get soft => plain ? colors.muted : ink.withValues(alpha: 0.72);
  Color get faint => plain ? colors.faint : ink.withValues(alpha: 0.55);
  /// Merah dan kuning tidak terbaca di atas warna pilihan sendiri.
  Color get alert => plain ? colors.danger : ink;
  Color get warn => plain ? colors.warning : ink;
  Color get track => plain ? colors.card : ink.withValues(alpha: 0.16);

  String text(String key) => fillTemplate(props[key] as String? ?? '', vars);
  double? get value => asNumber(vars[props['var']]);

  /// Warna isi, yang bisa bertingkat menurut nilainya.
  Color get level => zoneColor(props['zones'], value) ?? fill;

  /// Ikon bawaan atau gambar milik pengguna.
  Widget? icon(Object? name, {double? size, Color? color}) {
    if (iconNamed(name) case final icon?) return Icon(icon, size: size, color: color ?? ink);
    final image = assets?.image(name, side: (size ?? 100) * pixels);
    return image == null ? null : Image(image: image, width: size, height: size);
  }

  String? font(Object? name) => assets?.font(name) ?? fontFor(name);
}

class _Scaled extends StatelessWidget {
  const _Scaled({required this.scale, required this.child});

  final double scale;
  final Widget child;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, box) => FittedBox(
          fit: BoxFit.fill,
          child: SizedBox(
            width: box.maxWidth / scale,
            height: box.maxHeight / scale,
            child: child,
          ),
        ),
      );
}

const _figures = [FontFeature.tabularFigures()];

TextStyle faceStyle(Color ink, double size, FontWeight weight, {double height = 1.15}) => TextStyle(
      fontFamily: systemFont,
      color: ink,
      fontSize: size,
      fontWeight: weight,
      height: height,
      letterSpacing: 0,
      fontFeatures: _figures,
    );

/// Huruf yang ada di PC dan HP, dengan nama masing-masing.
const fontChoices = {
  '': 'Bawaan',
  'serif': 'Serif',
  'mono': 'Mesin ketik',
  'casual': 'Santai',
};

String? fontFor(Object? name) => switch (name) {
      'serif' => onPhone ? 'serif' : 'Georgia',
      'mono' => onPhone ? 'monospace' : monoFont,
      'casual' => onPhone ? 'casual' : 'Comic Sans MS',
      _ => systemFont,
    };

/// Keterangan di tengah widget yang isinya belum ada.
Widget faceMessage(FacePaint paint, String text) => Center(
      child: Padding(
        padding: EdgeInsets.all(paint.inset),
        child: Text(
          text,
          textAlign: TextAlign.center,
          maxLines: 5,
          overflow: TextOverflow.ellipsis,
          textScaler: TextScaler.noScaling,
          style: faceStyle(paint.soft, 12, FontWeight.w500, height: 1.3),
        ),
      ),
    );

Widget faceText(String text, TextStyle style, {TextAlign? align}) => Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      textAlign: align,
      textScaler: TextScaler.noScaling,
      style: style,
    );

/// Semua tulisan di sebuah tombol: yang utama, lalu tambahannya.
List<Map<String, dynamic>> labelsOf(Map<String, dynamic> props) => [
      props,
      for (final extra in props['labels'] as List? ?? const [])
        (extra as Map).cast<String, dynamic>(),
    ];

class _KeyFace extends StatelessWidget {
  const _KeyFace(this.paint);

  final FacePaint paint;

  @override
  Widget build(BuildContext context) {
    final props = paint.props;
    final icon = paint.icon(props['icon'], color: parseColor(props['iconColor']));
    final zoom = (props['iconSize'] as num? ?? 100) / 100;
    final labels = [
      for (final label in labelsOf(props))
        if ((label['label'] as String? ?? '').isNotEmpty) label,
    ];
    // Ikon dan satu tulisan ditata bertumpuk. Selain itu tulisannya bebas di sembilan posisi.
    final stacked = icon != null && labels.length == 1 && props['pos'] == null;
    final picture = icon is Icon ? FittedBox(child: icon) : icon;
    return Padding(
      padding: EdgeInsets.all(paint.inset * 0.8),
      child: stacked
          ? Column(
              children: [
                Expanded(
                  flex: 13,
                  child: Center(
                    child: FractionallySizedBox(
                      heightFactor: min(1, 0.82 * zoom),
                      widthFactor: 1,
                      child: picture,
                    ),
                  ),
                ),
                Expanded(flex: 7, child: _label(props, Alignment.center)),
              ],
            )
          : Stack(
              fit: StackFit.expand,
              children: [
                if (picture != null)
                  Center(
                    child: FractionallySizedBox(
                      heightFactor: min(1, 0.6 * zoom),
                      widthFactor: min(1, 0.6 * zoom),
                      child: picture,
                    ),
                  ),
                for (final label in labels) _label(label, spotOf(label['pos'])),
              ],
            ),
    );
  }

  Widget _label(Map<String, dynamic> label, Alignment at) {
    final ink = parseColor(label['textColor']) ?? paint.ink;
    return FitText(
      fillTemplate(label['label'] as String, paint.vars),
      max: 17 * (label['size'] as num? ?? 100) / 100,
      min: 5,
      align: at,
      style: faceStyle(
        ink,
        0,
        label['bold'] == false ? FontWeight.w400 : FontWeight.w600,
      ).copyWith(
        fontFamily: paint.font(label['font']),
        fontStyle: label['italic'] == true ? FontStyle.italic : null,
        shadows: ink == Colors.white && !paint.plain
            ? const [Shadow(color: Color(0x59000000), blurRadius: 3, offset: Offset(0, 1))]
            : null,
      ),
    );
  }
}

/// Sembilan posisi tulisan, dengan nama pendek lama untuk baris atas dan bawah.
const labelSpots = {
  'top-left': Alignment.topLeft,
  'top': Alignment.topCenter,
  'top-right': Alignment.topRight,
  'left': Alignment.centerLeft,
  'center': Alignment.center,
  'right': Alignment.centerRight,
  'bottom-left': Alignment.bottomLeft,
  'bottom': Alignment.bottomCenter,
  'bottom-right': Alignment.bottomRight,
};

Alignment spotOf(Object? name) => labelSpots[name] ?? Alignment.center;

class _SliderFace extends StatelessWidget {
  const _SliderFace(this.paint);

  final FacePaint paint;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, box) {
          final basis = min(box.maxWidth, box.maxHeight);
          final upright = box.maxHeight > box.maxWidth;
          final value = paint.value;
          final label = paint.text('label');
          final title = faceText(
              label, faceStyle(paint.soft, min(basis * 0.11, 16), FontWeight.w500));
          final number = faceText(value == null ? '–' : '${value.round()}',
              faceStyle(paint.ink, min(basis * 0.12, 18), FontWeight.w600));
          final picture = paint.icon(paint.props['icon'],
              size: min(basis * 0.16, 22), color: paint.soft);
          final gap = SizedBox.square(dimension: basis * 0.05);
          final track = CustomPaint(
            size: Size.infinite,
            painter: _Track(
              part: ((value ?? 0) / 100).clamp(0.0, 1.0),
              thick: min(basis * (upright ? 0.11 : 0.09), 14),
              fill: paint.level,
              rest: paint.track,
              ink: Colors.white,
            ),
          );
          return Padding(
            padding: EdgeInsets.all(paint.inset),
            child: upright
                ? Column(
                    children: [
                      if (picture != null) ...[picture, gap],
                      if (label.isNotEmpty) ...[title, gap],
                      Expanded(child: track),
                      gap,
                      number,
                    ],
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          if (picture != null) ...[picture, gap],
                          Expanded(child: title),
                          number,
                        ],
                      ),
                      Expanded(child: track),
                    ],
                  ),
          );
        },
      );
}

class _Track extends CustomPainter {
  _Track({
    required this.part,
    required this.thick,
    required this.fill,
    required this.rest,
    required this.ink,
  });

  final double part;
  final double thick;
  final Color fill;
  final Color rest;
  final Color ink;

  @override
  void paint(Canvas canvas, Size size) {
    final upright = size.height > size.width;
    final knob = thick * 1.25;
    final long = (upright ? size.height : size.width) - knob * 2;
    final at = knob + long * part;
    Offset point(double along) => upright
        ? Offset(size.width / 2, size.height - along)
        : Offset(along, size.height / 2);
    final line = Paint()
      ..strokeWidth = thick
      ..strokeCap = StrokeCap.round;
    final edge = thick / 2;
    canvas
      ..drawLine(point(edge), point(knob * 2 + long - edge), line..color = rest)
      ..drawLine(point(edge), point(at), line..color = fill)
      ..drawCircle(point(at), knob, Paint()..color = fill)
      ..drawCircle(point(at), knob - thick * 0.28, Paint()..color = ink);
  }

  @override
  bool shouldRepaint(_Track old) =>
      old.part != part || old.thick != thick || old.fill != fill || old.rest != rest;
}

/// Angka besar dengan grafik satu menit terakhir di bawahnya.
class _ChartFace extends StatefulWidget {
  const _ChartFace(this.paint);

  final FacePaint paint;

  @override
  State<_ChartFace> createState() => _ChartFaceState();
}

class _ChartFaceState extends State<_ChartFace> {
  static const _keep = 60;

  final _points = <double>[];
  late final Timer _timer;

  FacePaint get paint => widget.paint;

  @override
  void initState() {
    super.initState();
    if (paint.value case final value?) _points.add(value);
    // Dicatat tiap detik karena PC hanya mengirim nilai yang berubah.
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      final value = paint.value;
      if (value == null) return;
      setState(() {
        _points.add(value);
        if (_points.length > _keep) _points.removeAt(0);
      });
    });
  }

  @override
  void didUpdateWidget(_ChartFace old) {
    super.didUpdateWidget(old);
    if (old.paint.props['var'] != paint.props['var']) _points.clear();
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, box) {
          final basis = min(box.maxWidth, box.maxHeight);
          final value = paint.value;
          final label = paint.text('label');
          return Stack(
            children: [
              Positioned.fill(
                top: box.maxHeight * 0.66,
                child: CustomPaint(painter: _Line([..._points], paint.level, _keep)),
              ),
              if (label.isNotEmpty)
                Positioned(
                  left: paint.inset,
                  right: paint.inset,
                  top: paint.inset,
                  child: faceText(
                      label, faceStyle(paint.ink, min(basis * 0.11, 13), FontWeight.w600)),
                ),
              Center(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    faceText(value == null ? '–' : '${value.round()}',
                        faceStyle(paint.ink, min(basis * 0.26, 34), FontWeight.w700, height: 1)),
                    SizedBox(width: basis * 0.02),
                    faceText(paint.props['unit'] as String? ?? '%',
                        faceStyle(paint.soft, min(basis * 0.12, 14.5), FontWeight.w600, height: 1)),
                  ],
                ),
              ),
            ],
          );
        },
      );
}

class _Line extends CustomPainter {
  _Line(this.points, this.color, this.slots);

  final List<double> points;
  final Color color;
  final int slots;

  @override
  void paint(Canvas canvas, Size size) {
    if (points.isEmpty) return;
    double x(int i) => size.width * (slots - points.length + i) / (slots - 1);
    double y(double v) => size.height * (1 - (v / 100).clamp(0.0, 1.0) * 0.92) - 1.5;
    final line = Path()..moveTo(x(0), y(points.first));
    for (var i = 1; i < points.length; i++) {
      line.lineTo(x(i), y(points[i]));
    }
    final area = Path.from(line)
      ..lineTo(x(points.length - 1), size.height)
      ..lineTo(x(0), size.height)
      ..close();
    canvas
      ..drawPath(
        area,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [color.withValues(alpha: 0.35), color.withValues(alpha: 0.05)],
          ).createShader(Offset.zero & size),
      )
      ..drawPath(
        line,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..strokeJoin = StrokeJoin.round,
      );
  }

  @override
  bool shouldRepaint(_Line old) => true;
}

class _ClockFace extends StatefulWidget {
  const _ClockFace(this.paint);

  final FacePaint paint;

  @override
  State<_ClockFace> createState() => _ClockFaceState();
}

class _ClockFaceState extends State<_ClockFace> {
  static const _days = ['Senin', 'Selasa', 'Rabu', 'Kamis', 'Jumat', 'Sabtu', 'Minggu'];
  static const _months = [
    'Januari', 'Februari', 'Maret', 'April', 'Mei', 'Juni', 'Juli', //
    'Agustus', 'September', 'Oktober', 'November', 'Desember',
  ];

  late Timer _timer;

  FacePaint get paint => widget.paint;
  bool get _seconds => paint.props['seconds'] == true || paint.props['style'] == 'analog';

  @override
  void initState() {
    super.initState();
    _wait();
  }

  @override
  void didUpdateWidget(_ClockFace old) {
    super.didUpdateWidget(old);
    _timer.cancel();
    _wait();
  }

  /// Cukup bangun saat angka yang tampil berganti.
  void _wait() {
    final now = DateTime.now();
    final left = _seconds
        ? 1000 - now.millisecond
        : 60000 - now.second * 1000 - now.millisecond;
    _timer = Timer(Duration(milliseconds: left + 5), () {
      setState(() {});
      _wait();
    });
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    if (paint.props['style'] == 'analog') {
      return Padding(
        padding: EdgeInsets.all(paint.inset),
        child: CustomPaint(size: Size.infinite, painter: _Hands(now, paint)),
      );
    }
    String two(int n) => n.toString().padLeft(2, '0');
    final short = paint.props['hours'] == 12;
    final hour = short ? (now.hour + 11) % 12 + 1 : now.hour;
    final label = paint.text('label');
    return LayoutBuilder(
      builder: (context, box) {
        final basis = min(box.maxWidth, box.maxHeight);
        final gap = SizedBox(height: basis * 0.03);
        return Center(
          child: Padding(
            padding: EdgeInsets.all(paint.inset),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (label.isNotEmpty) ...[
                    faceText(label, faceStyle(paint.soft, basis * 0.08, FontWeight.w600)),
                    gap,
                  ],
                  faceText(
                    '${two(hour)}:${two(now.minute)}${_seconds ? ':${two(now.second)}' : ''}'
                    '${short ? (now.hour < 12 ? ' AM' : ' PM') : ''}',
                    faceStyle(paint.ink, basis * 0.24, FontWeight.w700, height: 1.1),
                  ),
                  if (paint.props['date'] != false) ...[
                    gap,
                    faceText(
                      '${_days[now.weekday - 1]}, ${now.day} ${_months[now.month - 1]}',
                      faceStyle(paint.faint, basis * 0.08, FontWeight.w500),
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _Hands extends CustomPainter {
  _Hands(this.now, this.paints);

  final DateTime now;
  final FacePaint paints;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final far = size.shortestSide / 2;
    Offset at(double turn, double reach) =>
        center + Offset.fromDirection(turn * 2 * pi - pi / 2, far * reach);
    Paint line(double width, Color color) => Paint()
      ..color = color
      ..strokeWidth = far * width
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i < 12; i++) {
      final big = i % 3 == 0;
      canvas.drawLine(at(i / 12, big ? 0.84 : 0.9), at(i / 12, 0.97),
          line(big ? 0.05 : 0.03, big ? paints.soft : paints.faint));
    }
    final minute = (now.minute + now.second / 60) / 60;
    canvas
      ..drawLine(center, at((now.hour % 12 + minute) / 12, 0.5), line(0.09, paints.ink))
      ..drawLine(center, at(minute, 0.74), line(0.06, paints.ink))
      ..drawLine(at(now.second / 60 + 0.5, 0.14), at(now.second / 60, 0.8), line(0.025, paints.fill))
      ..drawCircle(center, far * 0.065, Paint()..color = paints.fill);
  }

  @override
  bool shouldRepaint(_Hands old) => old.now != now || old.paints.ink != paints.ink;
}
