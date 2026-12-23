import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../lucide.dart';
import '../theme.dart';
import 'face_touch.dart';
import 'feeds.dart';
import 'tile_button.dart';
import 'tile_face.dart';

/// Suara di Discord: channel, siapa saja yang di dalam, dan tombol bisunya.
class DiscordFace extends StatefulWidget {
  const DiscordFace(this.paint, {super.key, this.feeds, this.actions});

  final FacePaint paint;
  final Feeds? feeds;

  /// Kosong berarti hanya pratinjau.
  final TileActions? actions;

  @override
  State<DiscordFace> createState() => _DiscordFaceState();
}

class _DiscordFaceState extends State<DiscordFace> {
  static const _loudest = 200.0;

  /// Orang yang volumenya sedang dibuka.
  String? _open;

  FacePaint get paint => widget.paint;

  void _do(String what, [Map<String, dynamic> more = const {}]) {
    if (vibrates) HapticFeedback.lightImpact();
    widget.actions?.discord(what, more);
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
          final voice = feeds['discord'];
          if (voice == null) return faceMessage(paint, 'Menghubungi Discord…');
          if (voice['problem'] case final String problem) return faceMessage(paint, problem);
          return LayoutBuilder(builder: (context, box) => _layout(voice, box.biggest));
        },
      ),
    );
  }

  Widget _layout(Map<String, dynamic> voice, Size size) {
    final channel = (voice['channel'] as Map?)?['name'] as String?;
    final people = [
      for (final person in voice['people'] as List? ?? const [])
        (person as Map).cast<String, dynamic>(),
    ];
    final edge = EdgeInsets.all(paint.inset);
    if (size.height < 180 && size.width < 180) return Padding(padding: edge, child: _square(voice, channel));
    final keys = _keys(voice, inside: channel != null);
    if (size.height < 180) {
      return Padding(
        padding: edge,
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  _title(channel),
                  if (channel != null && paint.props['people'] != false) ...[
                    const SizedBox(height: 7),
                    // Tempatnya sempit, jadi yang sedang bicara didahulukan.
                    _faces(
                      [
                        ...people.where((p) => p['speaking'] == true),
                        ...people.where((p) => p['speaking'] != true),
                      ],
                      size.width - keys.length * 44 - paint.inset * 2,
                    ),
                  ],
                ],
              ),
            ),
            for (final key in keys) ...[const SizedBox(width: 5), SizedBox(width: 39, height: 42, child: key)],
          ],
        ),
      );
    }
    return Padding(
      padding: edge,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _title(channel, count: people.length),
          const SizedBox(height: 6),
          Expanded(
            child: channel == null || paint.props['people'] == false
                ? const SizedBox()
                : ListView(
                    padding: EdgeInsets.zero,
                    children: [
                      for (final person in people) ...[
                        _person(person, narrow: size.width < 180),
                        if (_open == person['id'] && person['me'] != true) _mixer(person),
                      ],
                    ],
                  ),
          ),
          const SizedBox(height: 6),
          SizedBox(
            height: 42,
            child: Row(
              children: [
                for (final (i, key) in keys.indexed) ...[
                  if (i > 0) const SizedBox(width: 6),
                  Expanded(child: key),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Satu kotak hanya cukup untuk mic, jadi seluruhnya jadi tombol bisu.
  Widget _square(Map<String, dynamic> voice, String? channel) {
    final off = _micOff(voice);
    return FaceTouch(
      label: off ? 'Buka mic Discord' : 'Bisukan mic Discord',
      onTap: () => _do('mute'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(off ? Lucide.micOff : Lucide.mic, size: 28, color: off ? paint.colors.danger : paint.ink),
          const Spacer(),
          faceText(off ? 'Mic mati' : 'Mic nyala', faceStyle(paint.ink, 13, FontWeight.w700)),
          faceText(channel ?? 'Discord', faceStyle(paint.soft, 11, FontWeight.w500, height: 1.3)),
        ],
      ),
    );
  }

  Widget _title(String? channel, {int? count}) => Row(
        children: [
          Icon(Lucide.volume2, size: 16, color: channel == null ? paint.faint : paint.colors.success),
          const SizedBox(width: 6),
          Expanded(
            child: faceText(
              channel ?? 'Tidak di channel',
              faceStyle(channel == null ? paint.soft : paint.ink, 14, FontWeight.w700),
            ),
          ),
          if (channel != null && count != null)
            faceText('$count', faceStyle(paint.soft, 12, FontWeight.w600)),
        ],
      );

  /// Deret foto kecil. Yang tidak muat diringkas jadi angka.
  Widget _faces(List<Map<String, dynamic>> people, double width) {
    const each = 31.0;
    final fits = max(1, width ~/ each);
    final shown = people.length <= fits ? people.length : fits - 1;
    return Row(
      children: [
        for (final person in people.take(shown))
          Padding(padding: const EdgeInsets.only(right: 5), child: _avatar(person, 26)),
        if (shown < people.length)
          Flexible(
            child: faceText('+${people.length - shown}', faceStyle(paint.soft, 12, FontWeight.w600)),
          ),
      ],
    );
  }

  Widget _avatar(Map<String, dynamic> person, double side) {
    final name = '${person['name']}'.trim();
    final speaking = person['speaking'] == true;
    return Semantics(
      label: speaking ? '$name sedang bicara' : name,
      excludeSemantics: true,
      child: Container(
        width: side,
        height: side,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: soundColor('${person['id']}'),
          border: Border.all(
            color: speaking ? paint.colors.success : Colors.transparent,
            width: 2.5,
            strokeAlign: BorderSide.strokeAlignOutside,
          ),
        ),
        child: Text(
          name.isEmpty ? '?' : name.characters.first.toUpperCase(),
          textScaler: TextScaler.noScaling,
          style: faceStyle(inkOn(soundColor('${person['id']}')), side * 0.46, FontWeight.w700, height: 1),
        ),
      ),
    );
  }

  Widget _person(Map<String, dynamic> person, {required bool narrow}) {
    final me = person['me'] == true;
    final volume = (person['volume'] as num? ?? 100).round();
    final silenced = person['silenced'] == true;
    final note = faceStyle(silenced ? paint.colors.danger : paint.soft, 11.5, FontWeight.w600);
    return FaceTouch(
      label: me ? '${person['name']}' : 'Volume ${person['name']}',
      onTap: me
          ? null
          : () => setState(() {
                _open = _open == person['id'] ? null : person['id'] as String;
              }),
      child: SizedBox(
        height: 36,
        child: Row(
          children: [
            const SizedBox(width: 3),
            _avatar(person, 24),
            const SizedBox(width: 9),
            Expanded(child: faceText('${person['name']}', faceStyle(paint.ink, 13, FontWeight.w600))),
            if (person['deaf'] == true)
              Icon(Lucide.headphoneOff, size: 14, color: paint.faint)
            else if (person['muted'] == true)
              Icon(Lucide.micOff, size: 14, color: paint.faint),
            if (!me && !narrow && (silenced || volume != 100)) ...[
              const SizedBox(width: 6),
              faceText(silenced ? 'Bisu' : '$volume%', note),
            ],
          ],
        ),
      ),
    );
  }

  /// Volume satu orang, hanya terdengar berbeda di PC ini.
  Widget _mixer(Map<String, dynamic> person) {
    final id = person['id'] as String;
    final silenced = person['silenced'] == true;
    return SizedBox(
      height: 36,
      child: Row(
        children: [
          SizedBox(
            width: 30,
            child: FaceTouch(
              label: silenced ? 'Dengarkan ${person['name']}' : 'Bisukan ${person['name']}',
              onTap: () => _do('silence', {'user': id}),
              child: Icon(silenced ? Lucide.volumeX : Lucide.volume2,
                  size: 17, color: silenced ? paint.colors.danger : paint.soft),
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: FaceBar(
              paint,
              value: (person['volume'] as num? ?? 100).toDouble(),
              most: _loudest,
              off: silenced,
              onSet: (v) => widget.actions?.discord('volume', {'user': id, 'set': v}),
            ),
          ),
        ],
      ),
    );
  }

  /// Discord ikut membisukan mic selama tuli.
  static bool _micOff(Map<String, dynamic> voice) => voice['muted'] == true || voice['deaf'] == true;

  List<Widget> _keys(Map<String, dynamic> voice, {required bool inside}) {
    final (off, deaf) = (_micOff(voice), voice['deaf'] == true);
    Widget key(String what, String label, IconData icon, {bool alert = false}) =>
        FaceKey(paint, label: label, icon: icon, alert: alert, onTap: () => _do(what));
    return [
      key('mute', off ? 'Buka mic' : 'Bisukan mic', off ? Lucide.micOff : Lucide.mic, alert: off),
      key('deafen', deaf ? 'Dengarkan lagi' : 'Matikan suara Discord',
          deaf ? Lucide.headphoneOff : Lucide.headphones,
          alert: deaf),
      if (inside && paint.props['leave'] != false)
        key('leave', 'Keluar dari channel', Lucide.phoneOff),
    ];
  }
}
