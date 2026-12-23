import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'feeds.dart';
import 'music_face.dart';
import 'tile_button.dart';
import 'tile_face.dart';

/// Lirik lagu yang sedang diputar, bergulir mengikuti lagunya.
class LyricsFace extends StatefulWidget {
  const LyricsFace(this.paint, {super.key, this.feeds, this.actions});

  final FacePaint paint;
  final Feeds? feeds;

  /// Kosong berarti hanya pratinjau.
  final TileActions? actions;

  @override
  State<LyricsFace> createState() => _LyricsFaceState();
}

class _LyricsFaceState extends State<LyricsFace> {
  /// Setelah digulir dengan jari, liriknya tidak langsung ditarik kembali.
  static const _handsOff = Duration(seconds: 4);

  final _scroll = ScrollController();
  List<dynamic>? _lines;
  List<GlobalKey> _keys = const [];
  Timer? _next;
  Timer? _free;
  int _at = -1;

  FacePaint get paint => widget.paint;

  @override
  void initState() {
    super.initState();
    widget.feeds?.addListener(_changed);
    _read();
  }

  @override
  void didUpdateWidget(LyricsFace old) {
    super.didUpdateWidget(old);
    if (old.feeds == widget.feeds) return;
    old.feeds?.removeListener(_changed);
    widget.feeds?.addListener(_changed);
    _read();
  }

  @override
  void dispose() {
    widget.feeds?.removeListener(_changed);
    _next?.cancel();
    _free?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  void _changed() => setState(_read);

  void _read() {
    final lines = widget.feeds?['lyrics']?['lines'] as List?;
    if (!identical(lines, _lines)) {
      _lines = lines;
      _keys = [for (final _ in lines ?? const []) GlobalKey()];
      _at = -1;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scroll.hasClients) _scroll.jumpTo(0);
      });
    }
    _follow();
  }

  /// Mencari baris yang sedang dinyanyikan, lalu menunggu sampai baris berikutnya.
  void _follow() {
    _next?.cancel();
    final (lines, song, feeds) = (_lines, widget.feeds?['music'], widget.feeds);
    if (lines == null || song == null || feeds == null) return;
    final now = songPosition(song, feeds.now);
    final after = lines.indexWhere((line) => (line as List).first as int > now);
    final at = (after < 0 ? lines.length : after) - 1;
    if (at != _at) {
      _at = at;
      WidgetsBinding.instance.addPostFrameCallback((_) => _show());
    }
    if (after >= 0 && song['playing'] == true) {
      final wait = ((lines[after] as List).first as int) - now;
      _next = Timer(Duration(milliseconds: wait + 10), () => setState(_follow));
    }
  }

  void _show() {
    if (!mounted || _at < 0 || !_scroll.hasClients || (_free?.isActive ?? false)) return;
    final line = _keys[_at].currentContext?.findRenderObject();
    if (line == null) return;
    // Hanya daftar ini yang digulir, bukan halaman deck di luarnya.
    unawaited(_scroll.position.ensureVisible(
      line,
      alignment: 0.4,
      duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 300),
      curve: Curves.easeOutCubic,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final feeds = widget.feeds;
    if (feeds == null) return const SizedBox();
    final data = feeds['lyrics'];
    final text = switch (data) {
      null => 'Mengambil lirik…',
      {'off': true} => 'Lirik belum dinyalakan. Pilih widget ini di PC, lalu nyalakan pencariannya',
      {'searching': true} => 'Mencari lirik…',
      {'none': true} => 'Lirik lagu ini tidak ditemukan',
      {'instrumental': true} => 'Lagu ini tidak bersyair',
      {'problem': final problem} => '$problem',
      {'lines': _} || {'plain': _} => null,
      _ => 'Tidak ada lagu yang diputar',
    };
    if (text != null) return faceMessage(paint, text);
    final size = switch (paint.props['size']) { 'small' => 12.0, 'large' => 20.0, _ => 15.0 };
    final plain = data!['plain'] as List?;
    final canSeek = (feeds['music']?['can'] as Map?)?['seek'] == true;
    return IgnorePointer(
      ignoring: widget.actions == null,
      child: NotificationListener<UserScrollNotification>(
        onNotification: (_) {
          _free?.cancel();
          _free = Timer(_handsOff, _show);
          return false;
        },
        child: ScrollConfiguration(
          behavior: ScrollConfiguration.of(context).copyWith(
            scrollbars: false,
            dragDevices: PointerDeviceKind.values.toSet(),
          ),
          child: SingleChildScrollView(
            controller: _scroll,
            padding: EdgeInsets.all(paint.inset),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (plain != null)
                  for (final line in plain) _line('$line', size, paint.ink)
                else
                  for (final (i, line) in _lines!.indexed)
                    GestureDetector(
                      key: _keys[i],
                      behavior: HitTestBehavior.opaque,
                      onTap: !canSeek
                          ? null
                          : () {
                              if (vibrates) HapticFeedback.lightImpact();
                              _free?.cancel();
                              widget.actions?.music('seek', (line as List).first / 1000);
                            },
                      child: _line(
                        (line as List)[1] == '' ? '♪' : line[1] as String,
                        size,
                        i == _at ? paint.ink : paint.faint,
                      ),
                    ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _line(String text, double size, Color color) => Padding(
        padding: EdgeInsets.symmetric(vertical: size * 0.22),
        child: Text(
          text,
          textScaler: TextScaler.noScaling,
          style: faceStyle(color, size, FontWeight.w600, height: 1.25),
        ),
      );
}
