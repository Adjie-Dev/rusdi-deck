import 'dart:async';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../lucide.dart';
import '../theme.dart';
import 'feeds.dart';
import 'tile_button.dart';
import 'tile_face.dart';

/// Satu jalur suara: speaker, mic, atau aplikasi.
class Channel {
  Channel(this.group, Map<String, dynamic> json)
      : id = json['id'],
        name = group == 'apps' ? json['name'] : shortDevice(json['name']),
        fullName = json['name'],
        volume = (json['volume'] as num).toDouble(),
        muted = json['muted'] == true,
        main = json['main'] == true;

  /// `outs`, `ins`, atau `apps`.
  final String group;
  final String id;
  final String name;
  final String fullName;
  final double volume;
  final bool muted;

  /// Speaker atau mic yang sedang dipakai Windows.
  final bool main;
}

/// `Headphones (MCN-10)` cukup ditulis `MCN-10`, karena jenisnya sudah kelihatan dari ikon.
String shortDevice(String name) {
  final parts = RegExp(r'^(.*?)\s*\((.*)\)$').firstMatch(name);
  final front = parts?[1] ?? name;
  final common = RegExp(
    r'^(speakers?|headphones?|headset|microphone|mic|mikrofon|line( in)?)$',
    caseSensitive: false,
  );
  final kept = parts != null && common.hasMatch(front.trim()) ? parts[2]! : front;
  return kept.replaceFirst(RegExp(r'^\d+\s*-\s*'), '');
}

/// Speaker dan mic utama lebih dulu, lalu aplikasi, lalu perangkat lainnya.
List<Channel> channelsOf(Map<String, dynamic>? board, {Set<Object?> hidden = const {}}) {
  final all = [
    for (final group in const ['outs', 'ins', 'apps'])
      for (final json in board?[group] as List? ?? const [])
        Channel(group, (json as Map).cast<String, dynamic>()),
  ];
  return [
    ...all.where((c) => c.main),
    ...all.where((c) => c.group == 'apps'),
    ...all.where((c) => c.group != 'apps' && !c.main),
  ]..removeWhere((c) => hidden.contains(c.id));
}

class MixerFace extends StatelessWidget {
  const MixerFace(this.paint, {super.key, this.feeds, this.actions});

  static const _column = 58.0;
  static const _row = 40.0;

  final FacePaint paint;
  final Feeds? feeds;

  /// Kosong berarti hanya pratinjau.
  final TileActions? actions;

  @override
  Widget build(BuildContext context) {
    final feeds = this.feeds;
    if (feeds == null) return const SizedBox();
    return ListenableBuilder(
      listenable: feeds,
      builder: (context, _) {
        final board = feeds['mixer'];
        final hidden = {...?(paint.props['hide'] as List?)};
        final channels = channelsOf(board, hidden: hidden);
        if (channels.isEmpty) {
          return Center(
            child: Padding(
              padding: EdgeInsets.all(paint.inset),
              child: Text(
                board == null ? 'Membaca volume…' : 'Semua jalur disembunyikan',
                textAlign: TextAlign.center,
                textScaler: TextScaler.noScaling,
                style: faceStyle(paint.soft, 12, FontWeight.w500),
              ),
            ),
          );
        }
        return LayoutBuilder(builder: (context, box) => _strip(context, box, channels));
      },
    );
  }

  Widget _strip(BuildContext context, BoxConstraints box, List<Channel> channels) {
    final upright = switch (paint.props['dir']) {
      'up' => true,
      'flat' => false,
      _ => box.maxHeight >= 200 && box.maxWidth >= box.maxHeight * 0.9,
    };
    final edge = paint.inset;
    final room = (upright ? box.maxWidth : box.maxHeight) - edge * 2;
    final least = upright ? _column : _row;
    // Kalau tidak muat, sisakan potongan jalur berikutnya sebagai tanda bisa digeser.
    final fits = room / least;
    final side = channels.length <= fits
        ? min(room / channels.length, least * 1.5)
        : room / max(1, fits.floor() + (fits % 1 > 0.35 ? 0.5 : -0.5));
    return IgnorePointer(
      ignoring: actions == null,
      child: ScrollConfiguration(
        behavior: ScrollConfiguration.of(context).copyWith(
          scrollbars: false,
          dragDevices: PointerDeviceKind.values.toSet(),
        ),
        child: Center(
          child: ListView.builder(
            scrollDirection: upright ? Axis.horizontal : Axis.vertical,
            shrinkWrap: true,
            padding: EdgeInsets.symmetric(
              horizontal: upright ? edge : 0,
              vertical: upright ? 0 : edge,
            ),
            itemExtent: side,
            itemCount: channels.length,
            itemBuilder: (context, i) => Padding(
              padding: upright
                  ? EdgeInsets.symmetric(vertical: edge, horizontal: 3)
                  : EdgeInsets.symmetric(horizontal: edge),
              child: _Fader(
                key: ValueKey(channels[i].id),
                channel: channels[i],
                paint: paint,
                feeds: feeds!,
                actions: actions,
                upright: upright,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Fader extends StatefulWidget {
  const _Fader({
    super.key,
    required this.channel,
    required this.paint,
    required this.feeds,
    required this.actions,
    required this.upright,
  });

  final Channel channel;
  final FacePaint paint;
  final Feeds feeds;
  final TileActions? actions;
  final bool upright;

  @override
  State<_Fader> createState() => _FaderState();
}

class _FaderState extends State<_Fader> {
  static const _sendEvery = Duration(milliseconds: 50);
  static const _keepFor = Duration(milliseconds: 1200);

  final _track = GlobalKey();

  /// Nilai dari jari. Dipakai sampai PC selesai menyusul.
  double? _own;
  bool? _ownMute;
  Timer? _sent;
  Timer? _done;

  Channel get channel => widget.channel;
  FacePaint get paint => widget.paint;
  double get _volume => _own ?? channel.volume;
  bool get _muted => _ownMute ?? channel.muted;

  @override
  void dispose() {
    _sent?.cancel();
    _done?.cancel();
    super.dispose();
  }

  void _put(double value) {
    setState(() => _own = value.clamp(0.0, 100.0));
    _sent ??= Timer(_sendEvery, () {
      _sent = null;
      if (_own case final value?) widget.actions?.mix(channel.id, set: value.roundToDouble());
    });
  }

  /// Digeser relatif, jadi sentuhan tidak sengaja tidak melompatkan volume.
  void _drag(double by) {
    final size = _track.currentContext!.size!;
    final long = widget.upright ? size.height : size.width;
    _done?.cancel();
    _put(_volume + by / long * 100);
  }

  void _settle() {
    _done?.cancel();
    _done = Timer(_keepFor, () {
      if (mounted) setState(() => _own = _ownMute = null);
    });
  }

  void _step(double by) {
    _put(_volume + by);
    _settle();
  }

  void _mute() {
    final next = !_muted;
    setState(() => _ownMute = next);
    widget.actions?.mix(channel.id, mute: next);
    _settle();
  }

  Future<void> _pickDevice(BuildContext context) async {
    final c = context.colors;
    final box = context.findRenderObject()! as RenderBox;
    final screen = Navigator.of(context).overlay!.context.findRenderObject()! as RenderBox;
    final from = box.localToGlobal(Offset.zero, ancestor: screen);
    final to = box.localToGlobal(box.size.bottomRight(Offset.zero), ancestor: screen);
    final all = channelsOf(widget.feeds['mixer']).where((d) => d.group == channel.group);
    final picked = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(Rect.fromPoints(from, to), Offset.zero & screen.size),
      color: c.elevated,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Corner.large),
        side: BorderSide(color: c.borderLight),
      ),
      items: [
        for (final device in all)
          PopupMenuItem(
            value: device.id,
            child: Row(
              children: [
                Expanded(child: Text(device.fullName, overflow: TextOverflow.ellipsis)),
                const SizedBox(width: 10),
                Icon(Lucide.check, size: 16, color: device.main ? c.accent : Colors.transparent),
              ],
            ),
          ),
      ],
    );
    if (picked != null && picked != channel.id) widget.actions?.useDevice(picked);
  }

  @override
  Widget build(BuildContext context) {
    final upright = widget.upright;
    final icon = Semantics(
      button: true,
      label: _muted ? 'Bunyikan ${channel.name}' : 'Bisukan ${channel.name}',
      excludeSemantics: true,
      onTap: _mute,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _mute,
        child: SizedBox.square(
          dimension: 30,
          child: Center(child: _Picture(channel: channel, paint: paint, feeds: widget.feeds, muted: _muted)),
        ),
      ),
    );
    final number = faceText(
      _muted ? 'bisu' : '${_volume.round()}',
      faceStyle(_muted ? paint.colors.danger : paint.ink, 11.5, FontWeight.w700),
    );
    final track = Semantics(
      slider: true,
      label: channel.name,
      value: '${_volume.round()}%',
      increasedValue: '${min(100, _volume.round() + 5)}%',
      decreasedValue: '${max(0, _volume.round() - 5)}%',
      onIncrease: () => _step(5),
      onDecrease: () => _step(-5),
      child: CustomPaint(
        key: _track,
        size: Size.infinite,
        painter: _FaderPainter(
          part: _volume / 100,
          id: channel.id,
          levels: widget.feeds.levels,
          upright: upright,
          fill: _muted ? paint.faint : paint.fill,
          rest: paint.track,
          knob: _muted ? paint.soft : Colors.white,
        ),
      ),
    );
    final parts = upright
        ? Column(
            children: [
              icon,
              const SizedBox(height: 4),
              Expanded(child: track),
              const SizedBox(height: 4),
              number,
              _name(TextAlign.center),
            ],
          )
        : Row(
            children: [
              icon,
              const SizedBox(width: 6),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [_name(TextAlign.start), Expanded(child: track)],
                ),
              ),
              const SizedBox(width: 6),
              SizedBox(width: 26, child: Align(alignment: Alignment.centerRight, child: number)),
            ],
          );
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onVerticalDragUpdate: upright ? (d) => _drag(-d.delta.dy) : null,
      onVerticalDragEnd: upright ? (_) => _settle() : null,
      onVerticalDragCancel: upright ? _settle : null,
      onHorizontalDragUpdate: upright ? null : (d) => _drag(d.delta.dx),
      onHorizontalDragEnd: upright ? null : (_) => _settle(),
      onHorizontalDragCancel: upright ? null : _settle,
      child: parts,
    );
  }

  Widget _name(TextAlign align) {
    final style = faceStyle(paint.soft, 9.5, FontWeight.w500);
    if (!channel.main) {
      return SizedBox(
        height: 16,
        child: Align(
          alignment: align == TextAlign.center ? Alignment.center : Alignment.centerLeft,
          child: faceText(channel.name, style, align: align),
        ),
      );
    }
    final what = channel.group == 'ins' ? 'mic' : 'speaker';
    return Builder(
      builder: (context) => Semantics(
        button: true,
        label: 'Ganti $what, sekarang ${channel.name}',
        excludeSemantics: true,
        onTap: () => _pickDevice(context),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => _pickDevice(context),
          child: SizedBox(
            height: 16,
            child: Row(
              mainAxisAlignment:
                  align == TextAlign.center ? MainAxisAlignment.center : MainAxisAlignment.start,
              children: [
                Flexible(child: faceText(channel.name, style)),
                const SizedBox(width: 2),
                Icon(Lucide.chevronDown, size: 9, color: paint.soft),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Picture extends StatelessWidget {
  const _Picture({
    required this.channel,
    required this.paint,
    required this.feeds,
    required this.muted,
  });

  final Channel channel;
  final FacePaint paint;
  final Feeds feeds;
  final bool muted;

  @override
  Widget build(BuildContext context) {
    final ui.Image? image = feeds.icons[channel.id];
    final picture = image != null
        ? RawImage(image: image, width: 24, height: 24, filterQuality: FilterQuality.medium)
        : Icon(
            switch (channel.group) {
              'ins' => Lucide.mic,
              'outs' => muted ? Lucide.volumeX : Lucide.volume2,
              _ => Lucide.appWindow,
            },
            size: 20,
            color: paint.ink,
          );
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Opacity(opacity: muted ? 0.4 : 1, child: picture),
        if (muted && (image != null || channel.group != 'outs'))
          Positioned(
            right: -5,
            bottom: -4,
            child: Icon(Lucide.volumeX, size: 13, color: paint.colors.danger),
          ),
      ],
    );
  }
}

class _FaderPainter extends CustomPainter {
  _FaderPainter({
    required this.part,
    required this.id,
    required this.levels,
    required this.upright,
    required this.fill,
    required this.rest,
    required this.knob,
  }) : super(repaint: levels);

  static const _thick = 7.0;
  static const _knob = 7.5;

  final double part;
  final String id;
  final ValueNotifier<Map<String, dynamic>> levels;
  final bool upright;
  final Color fill;
  final Color rest;
  final Color knob;

  @override
  void paint(Canvas canvas, Size size) {
    final long = (upright ? size.height : size.width) - _knob * 2;
    if (long <= 0) return;
    Offset point(double along) => upright
        ? Offset(size.width / 2, size.height - along)
        : Offset(along, size.height / 2);
    final at = _knob + long * part.clamp(0.0, 1.0);
    final line = Paint()
      ..strokeWidth = _thick
      ..strokeCap = StrokeCap.round;
    canvas
      ..drawLine(point(_thick / 2), point(_knob * 2 + long - _thick / 2), line..color = rest)
      ..drawLine(point(_thick / 2), point(at), line..color = fill.withValues(alpha: 0.45));
    final level = (levels.value[id] as num? ?? 0) / 100;
    if (level > 0) {
      canvas.drawLine(point(_thick / 2), point(max(_thick / 2, at * level)), line..color = fill);
    }
    canvas
      ..drawCircle(point(at), _knob, Paint()..color = fill)
      ..drawCircle(point(at), _knob - 2, Paint()..color = knob);
  }

  @override
  bool shouldRepaint(_FaderPainter old) =>
      old.part != part || old.fill != fill || old.rest != rest || old.knob != knob;
}
