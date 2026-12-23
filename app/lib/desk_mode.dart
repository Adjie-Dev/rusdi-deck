import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';

import 'lucide.dart';
import 'net/device.dart';
import 'net/host_link.dart';

/// Pilihan untuk HP yang ditaruh di meja, dari pengaturan HP.
class DeskPrefs {
  DeskPrefs(Map<String, dynamic> prefs)
      : after = Duration(minutes: (prefs['dim'] as num? ?? 5).toInt()),
        rest = prefs['rest'] as String? ?? 'clock',
        level = (prefs['dimLevel'] as num? ?? 10).toInt(),
        brightness = (prefs['brightness'] as num?)?.toInt();

  /// Nol berarti tidak pernah redup sendiri.
  final Duration after;

  /// Yang tampil selagi redup: `clock`, `deck`, atau `black`.
  final String rest;
  final int level;

  /// Kosong berarti mengikuti kecerahan HP.
  final int? brightness;

  static const afterChoices = {
    '0': 'Tidak pernah',
    '1': 'Setelah 1 menit',
    '2': 'Setelah 2 menit',
    '5': 'Setelah 5 menit',
    '10': 'Setelah 10 menit',
    '30': 'Setelah 30 menit',
  };
  static const restChoices = {
    'clock': 'Jam dan lagu yang diputar',
    'deck': 'Deck tetap terlihat',
    'black': 'Layar hitam',
  };
  static const levelChoices = {'3': 'Sangat redup', '10': 'Redup', '30': 'Agak redup'};
}

/// Meredupkan layar selagi HP tidak disentuh. Sentuhan pertama hanya membangunkan.
class DeskMode extends StatefulWidget {
  const DeskMode({super.key, required this.link, required this.child});

  final HostLink link;
  final Widget child;

  @override
  State<DeskMode> createState() => _DeskModeState();
}

class _DeskModeState extends State<DeskMode> {
  Timer? _idle;
  bool _resting = false;
  ({Duration after, int? light})? _applied;
  late final StreamSubscription<bool> _orders;
  late final AppLifecycleListener _lifecycle;

  HostLink get link => widget.link;
  DeskPrefs get prefs => DeskPrefs(link.prefs);

  @override
  void initState() {
    super.initState();
    _orders = link.rests.stream.listen((rest) => rest ? _rest() : _wake());
    _lifecycle = AppLifecycleListener(onHide: _wake);
    link.addListener(_apply);
    _apply();
  }

  @override
  void dispose() {
    link.removeListener(_apply);
    _lifecycle.dispose();
    _orders.cancel();
    _idle?.cancel();
    super.dispose();
  }

  /// Menerapkan pengaturan yang baru diubah.
  void _apply() {
    final now = prefs;
    final light = _resting ? now.level : now.brightness;
    final next = (after: now.after, light: light);
    if (next == _applied) return;
    final waits = next.after != _applied?.after;
    final shines = _applied == null ? light != null : light != _applied!.light;
    _applied = next;
    if (shines) unawaited(Device.brightness(light));
    if (waits && !_resting) _wait();
  }

  void _wait() {
    _idle?.cancel();
    final after = prefs.after;
    _idle = after == Duration.zero ? null : Timer(after, _rest);
  }

  void _rest() {
    if (_resting || link.host == null) return;
    _idle?.cancel();
    setState(() => _resting = true);
    link.cover(switch (prefs.rest) {
      'deck' => null,
      'black' => const {},
      _ => const {'music'},
    });
    _apply();
  }

  void _wake() {
    _wait();
    if (!_resting) return;
    setState(() => _resting = false);
    link.cover(null);
    _apply();
  }

  @override
  Widget build(BuildContext context) => Stack(
        fit: StackFit.expand,
        children: [
          Listener(
            behavior: HitTestBehavior.translucent,
            onPointerDown: (_) => _wait(),
            onPointerUp: (_) => _wait(),
            child: TickerMode(
              enabled: !_resting || prefs.rest == 'deck',
              child: widget.child,
            ),
          ),
          if (_resting)
            Semantics(
              button: true,
              label: 'Bangunkan layar',
              child: Listener(
                behavior: HitTestBehavior.opaque,
                // Dilepas dulu baru bangun, supaya sentuhan ini tidak ikut menekan tombol di bawahnya.
                onPointerUp: (_) => _wake(),
                child: switch (prefs.rest) {
                  'deck' => const SizedBox.expand(),
                  'black' => const ColoredBox(color: Colors.black),
                  _ => RestClock(link: link),
                },
              ),
            ),
        ],
      );
}

/// Jam dan lagu di atas hitam. Letaknya bergeser tiap menit supaya layar tidak berbekas.
class RestClock extends StatefulWidget {
  const RestClock({super.key, required this.link, this.time = DateTime.now});

  final HostLink link;
  final DateTime Function() time;

  @override
  State<RestClock> createState() => _RestClockState();
}

class _RestClockState extends State<RestClock> {
  static const _days = ['Senin', 'Selasa', 'Rabu', 'Kamis', 'Jumat', 'Sabtu', 'Minggu'];
  static const _months = [
    'Januari', 'Februari', 'Maret', 'April', 'Mei', 'Juni', 'Juli', //
    'Agustus', 'September', 'Oktober', 'November', 'Desember',
  ];
  static const _bright = Color(0xFFE5E5E5);
  static const _soft = Color(0xFF9A9A9A);

  late Timer _minute;

  @override
  void initState() {
    super.initState();
    _next();
  }

  void _next() {
    final now = widget.time();
    _minute = Timer(Duration(milliseconds: 60050 - now.second * 1000 - now.millisecond), () {
      setState(() {});
      _next();
    });
  }

  @override
  void dispose() {
    _minute.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final now = widget.time();
    final minute = now.hour * 60 + now.minute;
    String two(int n) => '$n'.padLeft(2, '0');
    return Material(
      color: Colors.black,
      child: SafeArea(
        minimum: const EdgeInsets.all(28),
        child: AnimatedAlign(
          alignment: Alignment(sin(minute * 0.61), cos(minute * 0.37)),
          duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(seconds: 4),
          curve: Curves.easeInOut,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('${two(now.hour)}:${two(now.minute)}',
                    style: const TextStyle(
                      fontSize: 92,
                      height: 1,
                      fontWeight: FontWeight.w500,
                      color: _bright,
                      fontFeatures: [FontFeature.tabularFigures()],
                    )),
                const SizedBox(height: 10),
                Text('${_days[now.weekday - 1]}, ${now.day} ${_months[now.month - 1]}',
                    style: const TextStyle(fontSize: 17, color: _soft)),
                ListenableBuilder(listenable: widget.link.feeds, builder: (context, _) => _song()),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _song() {
    final song = widget.link.feeds['music'];
    if (song == null || song['playing'] != true) return const SizedBox.shrink();
    final words = [song['title'], song['artist']].whereType<String>().where((s) => s.isNotEmpty);
    if (words.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 22),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Lucide.music, size: 16, color: _soft),
          const SizedBox(width: 8),
          Flexible(
            child: Text(words.join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 16, color: _soft)),
          ),
        ],
      ),
    );
  }
}
