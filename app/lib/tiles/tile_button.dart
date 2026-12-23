import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../model/deck.dart';
import 'feeds.dart';
import 'template.dart';
import 'tile_face.dart';

/// Yang bisa dilakukan jari pada sebuah tombol.
abstract interface class TileActions {
  void press(String tile, String kind);
  void slide(String tile, double value);

  /// Meminta data baru untuk widget yang isinya dikirim PC.
  void refresh(String kind);

  /// Mengatur satu jalur di volume mixer.
  void mix(String id, {double? set, bool? mute});

  /// Menjadikan sebuah speaker atau mic sebagai yang utama di Windows.
  void useDevice(String id);

  /// Perintah untuk pemutar musik di PC, misalnya `next`, atau `seek` dengan detiknya.
  void music(String what, [Object? value]);

  /// Perintah untuk Discord di PC, misalnya `mute`, atau `volume` untuk satu orang.
  void discord(String what, [Map<String, dynamic> more = const {}]);

  /// Perintah untuk OBS atau Streamlabs di PC, misalnya `record`, atau `scene` dengan namanya.
  void studio(String what, [Map<String, dynamic> more = const {}]);

  /// Perintah untuk hitung mundur dan stopwatch: `toggle`, `reset`, `lap`, atau `add` milidetik.
  void timer(String tile, String what, [int by = 0]);

  /// Perintah untuk satu daftar tugas, misalnya `toggle` dengan nomornya.
  void todo(String list, String what, [Map<String, dynamic> more = const {}]);

  /// Membuka tautan meeting sebuah acara di PC.
  void joinEvent(String id);

  Feeds get feeds;
}

/// Widget yang bagian-bagiannya disentuh sendiri, jadi tidak punya aksi untuk seluruh widget.
const ownTouch = {
  'mixer', 'agenda', 'music', 'lyrics', 'discord', 'studio', 'chat', 'timer', 'todo', //
};

/// Widget yang diketuk untuk meminta data baru, selama tidak diberi aksi lain.
const refreshable = {'limits', 'weather'};

/// Getar saat ditekan, diatur dari pengaturan HP.
bool vibrates = true;

class TileButton extends StatefulWidget {
  const TileButton({
    super.key,
    required this.tile,
    required this.actions,
    required this.cell,
    this.look = const GridLook(),
    this.vars = const {},
    this.playing = false,
    this.scrolls = false,
  });

  final Tile tile;
  final TileActions actions;
  final double cell;
  final GridLook look;
  final Map<String, dynamic> vars;
  final bool playing;

  /// Di daftar yang bisa digulir, sentuhan ditahan sebentar supaya menggulir tidak membunyikan suara.
  final bool scrolls;

  @override
  State<TileButton> createState() => _TileButtonState();
}

class _TileButtonState extends State<TileButton> {
  static const _scrollCheck = Duration(milliseconds: 70);
  static const _holdAfter = Duration(milliseconds: 450);
  static const _doubleWithin = Duration(milliseconds: 260);
  static const _slideEvery = Duration(milliseconds: 50);
  static const _slop = 14.0;

  Offset? _start;
  Timer? _late;
  Timer? _hold;
  Timer? _double;
  bool _held = false;

  double? _sliding;
  Timer? _slideSent;
  Timer? _slideDone;

  Tile get tile => widget.tile;
  bool _has(String kind) => tile.triggers.contains(kind);

  void _fire(String kind) {
    if (vibrates) HapticFeedback.lightImpact();
    widget.actions.press(tile.id, kind);
  }

  void _down(PointerDownEvent event) {
    if (_start != null) return;
    setState(() => _start = event.position);
    if (tile.kind == 'slider') return _slideTo(event.localPosition);
    _held = false;
    if (_has('down')) {
      if (widget.scrolls) {
        _late = Timer(_scrollCheck, () {
          _late = null;
          _fire('down');
        });
      } else {
        _fire('down');
      }
    }
    if (_has('hold')) {
      _hold = Timer(_holdAfter, () {
        _held = true;
        _fire('hold');
      });
    }
  }

  void _move(PointerMoveEvent event) {
    final start = _start;
    if (start == null) return;
    if (tile.kind == 'slider') return _slideTo(event.localPosition);
    if ((event.position - start).distance > _slop) _release(cancelled: true);
  }

  void _release({required bool cancelled}) {
    if (_start == null) return;
    final waiting = _late != null;
    _late?.cancel();
    _late = null;
    _hold?.cancel();
    setState(() => _start = null);
    if (tile.kind == 'slider') return _endSlide();
    if (cancelled || _held) return;
    if (refreshable.contains(tile.kind) && tile.triggers.isEmpty) {
      if (vibrates) HapticFeedback.lightImpact();
      return widget.actions.refresh(tile.kind);
    }
    if (waiting) _fire('down');
    if (_has('double')) {
      if (_double?.isActive ?? false) {
        _double!.cancel();
        _fire('double');
      } else {
        _double = Timer(_doubleWithin, () {
          if (_has('tap')) _fire('tap');
        });
      }
    } else if (_has('tap')) {
      _fire('tap');
    }
  }

  void _slideTo(Offset at) {
    final size = context.size!;
    final part = size.height > size.width ? 1 - at.dy / size.height : at.dx / size.width;
    setState(() => _sliding = (part.clamp(0.0, 1.0) * 100).roundToDouble());
    _slideSent ??= Timer(_slideEvery, () {
      _slideSent = null;
      if (_sliding case final value?) widget.actions.slide(tile.id, value);
    });
  }

  void _endSlide() {
    if (_sliding case final value?) widget.actions.slide(tile.id, value);
    // Nilai lama dari PC masih bisa datang sesaat, jadi posisi jari dipertahankan dulu.
    _slideDone?.cancel();
    _slideDone = Timer(const Duration(milliseconds: 1200), () {
      if (mounted && _start == null) setState(() => _sliding = null);
    });
  }

  @override
  void dispose() {
    for (final timer in [_late, _hold, _double, _slideSent, _slideDone]) {
      timer?.cancel();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (ownTouch.contains(tile.kind)) {
      return TileFace(
        tile: tile,
        cell: widget.cell,
        look: widget.look,
        vars: widget.vars,
        feeds: widget.actions.feeds,
        actions: widget.actions,
      );
    }
    final pressed = _start != null && tile.kind != 'slider';
    final sliding = _sliding;
    return Semantics(
      button: true,
      label: fillTemplate(tile.label, widget.vars),
      onTap: () => widget.actions.press(tile.id, _has('down') ? 'down' : 'tap'),
      excludeSemantics: true,
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: _down,
        onPointerMove: _move,
        onPointerUp: (_) => _release(cancelled: false),
        onPointerCancel: (_) => _release(cancelled: true),
        child: AnimatedScale(
          scale: pressed ? 0.95 : 1,
          duration: Duration(milliseconds: pressed ? 40 : 120),
          curve: Curves.easeOut,
          child: TileFace(
            tile: tile,
            cell: widget.cell,
            look: widget.look,
            playing: widget.playing,
            feeds: widget.actions.feeds,
            vars: sliding == null ? widget.vars : {...widget.vars, '${tile.props['var']}': sliding},
          ),
        ),
      ),
    );
  }
}
