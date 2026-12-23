import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../lucide.dart';
import 'face_touch.dart';
import 'feeds.dart';
import 'tile_button.dart';
import 'tile_face.dart';

/// Posisi lagu sekarang dalam milidetik.
int songPosition(Map<String, dynamic> song, int now) {
  final length = (song['length'] as num? ?? 0).toInt();
  final at = switch (song) {
    {'start': final num start} => now - start.toInt(),
    {'position': final num position} => position.toInt(),
    _ => 0,
  };
  return at.clamp(0, length > 0 ? length : 1 << 40);
}

/// `3:25`, atau `1:02:09` untuk yang lebih dari satu jam.
String songTime(int ms) {
  final seconds = ms ~/ 1000;
  String two(int n) => '$n'.padLeft(2, '0');
  final (h, m, s) = (seconds ~/ 3600, seconds ~/ 60 % 60, seconds % 60);
  return h > 0 ? '$h:${two(m)}:${two(s)}' : '$m:${two(s)}';
}

/// Lagu yang sedang diputar di aplikasi mana pun di PC, dengan sampul dan tombolnya.
class MusicFace extends StatefulWidget {
  const MusicFace(this.paint, {super.key, this.feeds, this.actions});

  final FacePaint paint;
  final Feeds? feeds;

  /// Kosong berarti hanya pratinjau.
  final TileActions? actions;

  @override
  State<MusicFace> createState() => _MusicFaceState();
}

class _MusicFaceState extends State<MusicFace> {
  static const _settle = Duration(milliseconds: 1200);

  late final Timer _second;

  /// Bagian lagu yang sedang dituju jari, 0 sampai 1.
  double? _seeking;
  Timer? _sought;

  FacePaint get paint => widget.paint;

  @override
  void initState() {
    super.initState();
    _second = Timer.periodic(const Duration(seconds: 1), (_) {
      if (widget.feeds?['music']?['playing'] == true) setState(() {});
    });
  }

  @override
  void dispose() {
    _second.cancel();
    _sought?.cancel();
    super.dispose();
  }

  void _do(String what, [Object? value]) {
    if (vibrates) HapticFeedback.lightImpact();
    widget.actions?.music(what, value);
  }

  @override
  Widget build(BuildContext context) {
    final feeds = widget.feeds;
    if (feeds == null) return const SizedBox();
    return IgnorePointer(
      ignoring: widget.actions == null,
      child: ListenableBuilder(
        listenable: Listenable.merge([feeds, feeds.assets]),
        builder: (context, _) {
          final song = feeds['music'];
          if (song == null || song['app'] == null) return faceMessage(paint, 'Tidak ada lagu yang diputar');
          return LayoutBuilder(builder: (context, box) => _layout(song, feeds, box.biggest));
        },
      ),
    );
  }

  Widget _layout(Map<String, dynamic> song, Feeds feeds, Size size) {
    final tall = size.height >= 180;
    final small = size.width < 180 && !tall;
    final cover = feeds.assets.image(
      song['cover'],
      side: max(size.width, size.height) * paint.pixels,
    );
    final style = paint.props['style'] ?? (tall || small ? 'cover' : 'side');
    final look = _Look(
      song: song,
      ink: paint.ink,
      soft: paint.soft,
      faint: paint.faint,
      track: paint.track,
      fill: paint.fill,
    );
    if (style == 'side' && tall) {
      final side = min(size.width * 0.42, size.height * 0.5);
      return Padding(
        padding: EdgeInsets.all(paint.inset),
        child: _panel(look, feeds, size, toggle: true, cover: _cover(look, cover, side)),
      );
    }
    if (style == 'side' && !small) {
      final side = min(size.height - paint.inset * 2, size.width * 0.42);
      return Padding(
        padding: EdgeInsets.all(paint.inset),
        child: Row(
          children: [
            _cover(look, cover, side),
            const SizedBox(width: 10),
            Expanded(child: _panel(look, feeds, Size(size.width - side - 34, size.height), toggle: false)),
          ],
        ),
      );
    }
    final filled = style == 'cover' && cover != null;
    final shown = filled ? look.over() : look;
    final content = Padding(
      padding: EdgeInsets.all(paint.inset),
      child: small ? _square(shown) : _panel(shown, feeds, size, toggle: true),
    );
    if (!filled) return content;
    return Stack(
      fit: StackFit.expand,
      children: [
        Image(image: cover, fit: BoxFit.cover, gaplessPlayback: true),
        const DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0x40000000), Color(0x66000000), Color(0xD9000000)],
              stops: [0, 0.4, 1],
            ),
          ),
        ),
        content,
      ],
    );
  }

  Widget _cover(_Look look, ImageProvider? cover, double side) => FaceTouch(
        label: look.playing ? 'Jeda' : 'Putar',
        onTap: () => _do('toggle'),
        child: Container(
          width: side,
          height: side,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(color: look.track, borderRadius: BorderRadius.circular(12)),
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (cover != null) Image(image: cover, fit: BoxFit.cover, gaplessPlayback: true),
              Center(
                child: Container(
                  width: 42,
                  height: 42,
                  decoration: cover == null
                      ? null
                      : const BoxDecoration(color: Color(0x80000000), shape: BoxShape.circle),
                  child: Icon(look.playing ? Lucide.pause : Lucide.play,
                      size: 23, color: cover == null ? look.ink : Colors.white),
                ),
              ),
            ],
          ),
        ),
      );

  /// Satu kotak hanya cukup untuk judul, jadi seluruhnya jadi tombol putar.
  Widget _square(_Look look) => FaceTouch(
        label: '${look.title}, ${look.playing ? 'jeda' : 'putar'}',
        onTap: () => _do('toggle'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(look.playing ? Lucide.pause : Lucide.play, size: 26, color: look.ink),
            const Spacer(),
            _titles(look, 13, lines: 2),
          ],
        ),
      );

  Widget _titles(_Look look, double text, {int lines = 1}) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            look.title,
            maxLines: lines,
            overflow: TextOverflow.ellipsis,
            textScaler: TextScaler.noScaling,
            style: faceStyle(look.ink, text, FontWeight.w700, height: 1.2),
          ),
          if (look.artist.isNotEmpty)
            faceText(look.artist, faceStyle(look.soft, text * 0.84, FontWeight.w500, height: 1.3)),
        ],
      );

  Widget _panel(_Look look, Feeds feeds, Size size, {required bool toggle, Widget? cover}) {
    final tall = size.height >= 180;
    final apps = (look.song['apps'] as List? ?? const []).cast<Map<dynamic, dynamic>>();
    final length = (look.song['length'] as num? ?? 0).toInt();
    final bar = paint.props['bar'] != false && length > 0;
    final titles =
        _titles(look, tall ? (size.width > 300 ? 19 : 16) : 14, lines: tall ? (cover == null ? 2 : 4) : 1);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (tall && apps.length > 1) _source(look, apps),
        if (tall && cover == null) const Spacer(),
        if (cover == null)
          titles
        else
          Row(children: [cover, const SizedBox(width: 12), Expanded(child: titles)]),
        if (!tall || cover != null) const Spacer(),
        if (bar) _bar(look, feeds, length, full: tall, times: size.width >= 180),
        SizedBox(height: tall ? 46 : 42, child: _controls(look, size.width, toggle)),
      ],
    );
  }

  Widget _source(_Look look, List<Map<dynamic, dynamic>> apps) => FaceTouch(
        label: 'Diputar di ${look.song['app']}, ganti aplikasi',
        onTap: () => _choose(apps),
        child: SizedBox(
          height: 26,
          child: Row(
            children: [
              Flexible(child: faceText('${look.song['app']}', faceStyle(look.soft, 11.5, FontWeight.w600))),
              const SizedBox(width: 3),
              Icon(Lucide.chevronDown, size: 14, color: look.soft),
            ],
          ),
        ),
      );

  Future<void> _choose(List<Map<dynamic, dynamic>> apps) async {
    final id = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Kendalikan aplikasi'),
        children: [
          for (final app in apps)
            SimpleDialogOption(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
              onPressed: () => Navigator.pop(context, app['id'] as String),
              child: Row(
                children: [
                  Icon(app['playing'] == true ? Lucide.audioLines : Lucide.music, size: 18),
                  const SizedBox(width: 12),
                  Expanded(child: Text('${app['name']}')),
                ],
              ),
            ),
        ],
      ),
    );
    if (id != null) widget.actions?.music('use', id);
  }

  Widget _controls(_Look look, double width, bool toggle) {
    final can = look.song['can'] as Map? ?? const {};
    final extra = paint.props['extra'] != false && width >= 220;
    Widget key(String what, String label, IconData icon, {bool on = true, Color? color, double size = 21}) =>
        Expanded(
          child: FaceTouch(
            label: label,
            onTap: on ? () => _do(what) : null,
            child: Center(child: Icon(icon, size: size, color: on ? color ?? look.ink : look.faint)),
          ),
        );
    final repeat = look.song['repeat'];
    return Row(
      children: [
        if (extra && can['shuffle'] == true)
          key('shuffle', 'Acak', Lucide.shuffle,
              size: 17, color: look.song['shuffle'] == true ? look.fill : look.soft),
        key('previous', 'Lagu sebelumnya', Lucide.skipBack, on: can['previous'] == true),
        if (toggle)
          key('toggle', look.playing ? 'Jeda' : 'Putar', look.playing ? Lucide.pause : Lucide.play,
              size: 27),
        key('next', 'Lagu berikutnya', Lucide.skipForward, on: can['next'] == true),
        if (extra && can['repeat'] == true)
          key('repeat', 'Ulangi', repeat == 'track' ? Lucide.repeatOne : Lucide.repeat,
              size: 17, color: repeat == 'none' ? look.soft : look.fill),
      ],
    );
  }

  Widget _bar(_Look look, Feeds feeds, int length, {required bool full, required bool times}) {
    final at = _seeking == null
        ? songPosition(look.song, feeds.now)
        : (_seeking! * length).round();
    final line = Container(
      height: 4,
      alignment: Alignment.centerLeft,
      decoration: BoxDecoration(color: look.track, borderRadius: BorderRadius.circular(2)),
      child: FractionallySizedBox(
        widthFactor: (at / length).clamp(0.0, 1.0),
        child: Container(
          decoration: BoxDecoration(color: look.fill, borderRadius: BorderRadius.circular(2)),
        ),
      ),
    );
    if (!full) return line;
    final time = faceStyle(look.soft, 11, FontWeight.w600);
    final canSeek = (look.song['can'] as Map?)?['seek'] == true;
    return Row(
      children: [
        if (times) ...[faceText(songTime(at), time), const SizedBox(width: 8)],
        Expanded(
          child: LayoutBuilder(
            builder: (context, box) {
              void to(Offset at) =>
                  setState(() => _seeking = (at.dx / box.maxWidth).clamp(0.0, 1.0));
              void done() {
                if (_seeking case final part?) _do('seek', part * length / 1000);
                // Posisi lama masih bisa datang sesaat, jadi tempat jari dipertahankan dulu.
                _sought?.cancel();
                _sought = Timer(_settle, () => setState(() => _seeking = null));
              }

              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapDown: canSeek ? (d) => to(d.localPosition) : null,
                onTapUp: canSeek ? (_) => done() : null,
                onHorizontalDragStart: canSeek ? (d) => to(d.localPosition) : null,
                onHorizontalDragUpdate: canSeek ? (d) => to(d.localPosition) : null,
                onHorizontalDragEnd: canSeek ? (_) => done() : null,
                child: SizedBox(height: 30, child: Center(child: line)),
              );
            },
          ),
        ),
        if (times) ...[const SizedBox(width: 8), faceText(songTime(length), time)],
      ],
    );
  }
}

/// Lagu beserta warna yang cocok dengan latarnya.
class _Look {
  const _Look({
    required this.song,
    required this.ink,
    required this.soft,
    required this.faint,
    required this.track,
    required this.fill,
  });

  final Map<String, dynamic> song;
  final Color ink;
  final Color soft;
  final Color faint;
  final Color track;
  final Color fill;

  bool get playing => song['playing'] == true;
  String get title => switch (song['title']) {
        final String title when title.isNotEmpty => title,
        _ => '${song['app']}',
      };
  String get artist => song['artist'] as String? ?? '';

  /// Di atas gambar sampul, tulisannya selalu putih.
  _Look over() => _Look(
        song: song,
        ink: Colors.white,
        soft: const Color(0xCCFFFFFF),
        faint: const Color(0x73FFFFFF),
        track: const Color(0x4DFFFFFF),
        fill: Colors.white,
      );
}
