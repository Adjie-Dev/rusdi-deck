import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../lucide.dart';
import '../theme.dart';
import 'face_touch.dart';
import 'feeds.dart';
import 'tile_button.dart';
import 'tile_face.dart';

/// OBS atau Streamlabs: rekam, live, scene, sumber, dan suaranya.
class StudioFace extends StatefulWidget {
  const StudioFace(this.paint, {super.key, this.feeds, this.actions});

  final FacePaint paint;
  final Feeds? feeds;

  /// Kosong berarti hanya pratinjau.
  final TileActions? actions;

  @override
  State<StudioFace> createState() => _StudioFaceState();
}

class _StudioFaceState extends State<StudioFace> {
  Timer? _tick;
  Timer? _hinting;
  bool _hint = false;

  FacePaint get paint => widget.paint;

  @override
  void dispose() {
    _tick?.cancel();
    _hinting?.cancel();
    super.dispose();
  }

  void _do(String what, [Map<String, dynamic> more = const {}]) {
    if (vibrates) HapticFeedback.lightImpact();
    widget.actions?.studio(what, more);
  }

  /// Waktunya berjalan sendiri, jadi PC tidak perlu mengirim tiap detik.
  void _run(bool on) {
    if (on == (_tick != null)) return;
    _tick?.cancel();
    _tick = on ? Timer.periodic(const Duration(seconds: 1), (_) => setState(() {})) : null;
  }

  void _askToHold() {
    _hinting?.cancel();
    setState(() => _hint = true);
    _hinting = Timer(const Duration(seconds: 2), () => setState(() => _hint = false));
  }

  @override
  Widget build(BuildContext context) {
    final feeds = widget.feeds;
    if (feeds == null) return const SizedBox();
    return IgnorePointer(
      ignoring: widget.actions == null,
      child: ListenableBuilder(
        listenable: feeds,
        builder: (context, _) {
          final studio = feeds['studio'];
          _run(studio?['rec'] == true || studio?['live'] == true);
          if (studio == null) return faceMessage(paint, 'Menghubungi OBS…');
          if (studio['problem'] case final String problem) return faceMessage(paint, problem);
          return LayoutBuilder(builder: (context, box) => _layout(studio, box.biggest));
        },
      ),
    );
  }

  Widget _layout(Map<String, dynamic> studio, Size size) {
    final edge = EdgeInsets.all(paint.inset);
    if (size.width < 180 && size.height < 180) return Padding(padding: edge, child: _square(studio));
    final style = paint.props['style'];
    final keys = SizedBox(
      height: 42,
      child: Row(
        children: [
          for (final (i, key) in _keys(studio).indexed) ...[
            if (i > 0) const SizedBox(width: 6),
            Expanded(child: key),
          ],
        ],
      ),
    );
    final body = switch (style) {
      'items' => _items(studio),
      'sounds' => _sounds(studio),
      _ when size.height < 180 => null,
      _ => _scenes(studio, size.width),
    };
    return Padding(
      padding: edge,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _status(studio, scene: body == null || style != null),
          const SizedBox(height: 8),
          Expanded(child: body ?? const SizedBox()),
          if (style == null) ...[if (body != null) const SizedBox(height: 8), keys],
        ],
      ),
    );
  }

  String _clock(Map<String, dynamic> studio, String since, {bool paused = false}) {
    final ms = paused
        ? studio['rec_time'] as num? ?? 0
        : (widget.feeds?.now ?? 0) - (studio[since] as num? ?? 0);
    final seconds = ms.clamp(0, double.infinity) ~/ 1000;
    String two(int n) => '$n'.padLeft(2, '0');
    final (h, m, s) = (seconds ~/ 3600, seconds ~/ 60 % 60, seconds % 60);
    return h > 0 ? '$h:${two(m)}:${two(s)}' : '$m:${two(s)}';
  }

  /// Satu kotak hanya cukup untuk merekam, jadi seluruhnya jadi tombol rekam.
  Widget _square(Map<String, dynamic> studio) {
    final (rec, paused) = (studio['rec'] == true, studio['paused'] == true);
    return FaceTouch(
      label: rec ? 'Berhenti merekam' : 'Mulai merekam',
      onTap: () => _do('record'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(rec ? Lucide.circleStop : Lucide.circleDot,
                  size: 28, color: rec ? paint.alert : paint.ink),
              const Spacer(),
              if (studio['live'] == true) Icon(Lucide.radio, size: 18, color: paint.alert),
            ],
          ),
          const Spacer(),
          faceText(rec ? _clock(studio, 'rec_since', paused: paused) : 'Rekam',
              faceStyle(paint.ink, rec ? 17 : 13, FontWeight.w700)),
          faceText(paused ? 'Dijeda' : '${studio['scene']}',
              faceStyle(paint.soft, 11, FontWeight.w500, height: 1.3)),
        ],
      ),
    );
  }

  Widget _status(Map<String, dynamic> studio, {required bool scene}) {
    final (rec, live) = (studio['rec'] == true, studio['live'] == true);
    final paused = studio['paused'] == true;
    final danger = paint.alert;
    final lost = studio['lost'] as num? ?? 0;
    final free = studio['free'] as num?;
    final warning = switch (null) {
      _ when _hint => 'Tahan untuk live',
      _ when live && lost >= 1 => '${'$lost'.replaceAll('.', ',')}% hilang',
      _ when rec && free != null && free < 10 => 'Sisa ${free.round()} GB',
      _ => null,
    };
    Widget running(IconData icon, String label, String time, Color color) => Semantics(
          label: '$label $time',
          excludeSemantics: true,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 15, color: color),
              const SizedBox(width: 5),
              faceText(time, faceStyle(paint.ink, 14, FontWeight.w700)),
              const SizedBox(width: 10),
            ],
          ),
        );
    return SizedBox(
      height: 18,
      child: Row(
        children: [
          if (rec)
            running(paused ? Lucide.pause : Lucide.circleDot, paused ? 'Rekaman dijeda' : 'Merekam',
                _clock(studio, 'rec_since', paused: paused), paused ? paint.warn : danger),
          if (live) running(Lucide.radio, 'Live', _clock(studio, 'live_since'), danger),
          Expanded(
            child: warning != null
                ? faceText(warning, faceStyle(paint.warn, 12, FontWeight.w700),
                    align: rec || live ? TextAlign.right : null)
                : faceText(
                    scene ? '${studio['scene']}' : (rec || live ? '' : '${studio['app']} siap'),
                    faceStyle(rec || live ? paint.soft : paint.ink, rec || live ? 12 : 14, FontWeight.w700),
                    align: rec || live ? TextAlign.right : null),
          ),
        ],
      ),
    );
  }

  Widget _scenes(Map<String, dynamic> studio, double width) {
    final scenes = (studio['scenes'] as List? ?? const []).cast<String>();
    return GridView.builder(
      padding: EdgeInsets.zero,
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: width < 180 ? 1 : (width / 126).floor(),
        mainAxisExtent: 38,
        mainAxisSpacing: 6,
        crossAxisSpacing: 6,
      ),
      itemCount: scenes.length,
      itemBuilder: (context, i) {
        final on = scenes[i] == studio['scene'];
        return FaceTouch(
          label: on ? 'Scene ${scenes[i]}, sedang tampil' : 'Scene ${scenes[i]}',
          onTap: on ? null : () => _do('scene', {'name': scenes[i]}),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: on ? paint.fill : paint.track,
              borderRadius: BorderRadius.circular(9),
            ),
            child: faceText(scenes[i],
                faceStyle(on ? inkOn(paint.fill) : paint.ink, 12.5, FontWeight.w600)),
          ),
        );
      },
    );
  }

  Widget _items(Map<String, dynamic> studio) {
    final items = (studio['items'] as List? ?? const []).cast<Map<dynamic, dynamic>>();
    if (items.isEmpty) return faceMessage(paint, 'Scene ini belum punya sumber');
    return ListView.builder(
      padding: EdgeInsets.zero,
      itemExtent: 38,
      itemCount: items.length,
      itemBuilder: (context, i) {
        final (name, on) = ('${items[i]['name']}', items[i]['on'] == true);
        return FaceTouch(
          label: on ? 'Sembunyikan $name' : 'Tampilkan $name',
          onTap: () => _do('item', {'name': name, 'scene': studio['scene'], 'to': !on}),
          child: Row(
            children: [
              Icon(on ? Lucide.eye : Lucide.eyeOff, size: 17, color: on ? paint.ink : paint.faint),
              const SizedBox(width: 9),
              Expanded(
                child: faceText(name, faceStyle(on ? paint.ink : paint.faint, 13, FontWeight.w600)),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _sounds(Map<String, dynamic> studio) {
    final sounds = (studio['sounds'] as List? ?? const []).cast<Map<dynamic, dynamic>>();
    if (sounds.isEmpty) return faceMessage(paint, 'Tidak ada sumber suara');
    return ListView.builder(
      padding: EdgeInsets.zero,
      itemExtent: 50,
      itemCount: sounds.length,
      itemBuilder: (context, i) {
        final (name, muted) = ('${sounds[i]['name']}', sounds[i]['muted'] == true);
        return Row(
          children: [
            SizedBox(
              width: 32,
              height: 44,
              child: FaceTouch(
                label: muted ? 'Nyalakan $name' : 'Bisukan $name',
                onTap: () => _do('mute', {'name': name, 'to': !muted}),
                child: Icon(muted ? Lucide.volumeX : Lucide.volume2,
                    size: 18, color: muted ? paint.alert : paint.soft),
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SizedBox(height: 4),
                  faceText(name, faceStyle(paint.ink, 12.5, FontWeight.w600)),
                  Expanded(
                    child: FaceBar(
                      paint,
                      key: ValueKey(name),
                      value: (sounds[i]['volume'] as num? ?? 0).toDouble(),
                      off: muted,
                      onSet: (v) => widget.actions?.studio('volume', {'name': name, 'set': v}),
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  List<Widget> _keys(Map<String, dynamic> studio) {
    final (rec, live) = (studio['rec'] == true, studio['live'] == true);
    final (paused, replay) = (studio['paused'] == true, studio['replay']);
    return [
      FaceKey(paint,
          label: rec ? 'Berhenti merekam' : 'Mulai merekam',
          icon: rec ? Lucide.circleStop : Lucide.circleDot,
          alert: rec,
          onTap: () => _do('record')),
      if (rec && studio['app'] == 'OBS')
        FaceKey(paint,
            label: paused ? 'Lanjutkan rekaman' : 'Jeda rekaman',
            icon: paused ? Lucide.play : Lucide.pause,
            onTap: () => _do('pause')),
      if (paint.props['live'] != false)
        FaceKey(paint,
            label: live ? 'Tahan untuk mengakhiri live' : 'Tahan untuk mulai live',
            icon: Lucide.radio,
            alert: live,
            onTap: _askToHold,
            onHold: () => _do('live', {'to': !live})),
      if (replay != null && paint.props['replay'] != false)
        FaceKey(paint,
            label: replay == true ? 'Simpan kejadian barusan' : 'Nyalakan replay buffer',
            icon: replay == true ? Lucide.save : Lucide.rotateCcw,
            onTap: () => _do(replay == true ? 'save_replay' : 'replay')),
    ];
  }
}
