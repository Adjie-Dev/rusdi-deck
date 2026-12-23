import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

import 'assets.dart';

/// Widget yang isinya dikirim PC. PC hanya mengambil datanya selama widgetnya terlihat.
const liveKinds = {
  'limits', 'mixer', 'agenda', 'music', 'lyrics', 'weather', 'discord', 'studio', 'chat', //
  'timer', 'todo',
};

/// Isi widget dari PC, di luar variabel.
class Feeds extends ChangeNotifier {
  Feeds();

  /// Contoh isi untuk daftar widget siap pakai di editor.
  Feeds.sample() {
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    _all.addAll({
      'limits': {
        'claude': {
          'at': now,
          'five': {'used': 31, 'resets': now + 2 * 3600},
          'week': {'used': 58, 'resets': now + 3 * 86400},
        },
        'codex': {
          'at': now,
          'five': {'used': 74, 'resets': now + 3600},
          'week': {'used': 22, 'resets': now + 5 * 86400},
        },
      },
      'mixer': {
        'outs': [
          {'id': 'out:1', 'name': 'Speakers (Realtek)', 'volume': 65, 'main': true},
        ],
        'ins': [
          {'id': 'in:1', 'name': 'Microphone (USB)', 'volume': 80, 'main': true},
        ],
        'apps': [
          {'id': 'app:1', 'name': 'Discord', 'volume': 90},
          {'id': 'app:2', 'name': 'Spotify', 'volume': 40},
        ],
      },
      'agenda': _sampleAgenda(),
      'music': {
        'app': 'Spotify',
        'title': 'Kangen',
        'artist': 'Dewa 19',
        'playing': false,
        'position': 84000,
        'length': 303000,
        'can': {'next': true, 'previous': true, 'seek': true, 'shuffle': true, 'repeat': true},
        'repeat': 'none',
      },
      'lyrics': {
        'lines': [
          [70000, 'Baris yang baru saja lewat'],
          [80000, 'Baris yang sedang dinyanyikan'],
          [90000, 'Baris berikutnya'],
          [96000, 'Dan seterusnya sampai lagunya habis'],
        ],
      },
      'weather': _sampleWeather(),
      'discord': {
        'muted': false,
        'deaf': false,
        'channel': {'id': '1', 'name': 'Ngobrol'},
        'people': [
          {'id': '1', 'name': 'Bagas', 'volume': 100, 'me': true},
          {'id': '2', 'name': 'Rani', 'volume': 120, 'speaking': true},
          {'id': '3', 'name': 'Dimas', 'volume': 80, 'muted': true},
        ],
      },
      'studio': {
        'app': 'OBS',
        'scene': 'Main',
        'scenes': ['Pembuka', 'Main', 'Istirahat', 'Ngobrol'],
        'items': [
          {'name': 'Webcam', 'on': true},
          {'name': 'Alert', 'on': false},
          {'name': 'Game', 'on': true},
        ],
        'sounds': [
          {'name': 'Mic', 'volume': 80, 'muted': false},
          {'name': 'Suara PC', 'volume': 55, 'muted': false},
          {'name': 'Musik', 'volume': 30, 'muted': true},
        ],
        'rec': false,
        'live': false,
        'replay': true,
      },
      'todo': {
        'lists': {
          'Tugas': [
            {'id': '1', 'text': 'Balas email klien'},
            {'id': '2', 'text': 'Beli kopi'},
            {'id': '3', 'text': 'Bayar listrik', 'done': true},
          ],
        },
      },
      'chat': {
        'channels': {
          'twitch': {'live': true, 'viewers': 34, 'title': 'Main santai sampai pagi'},
          'youtube': {'live': true, 'viewers': 12},
        },
        'messages': [
          {'from': 'twitch', 'kind': 'chat', 'name': 'Rani', 'text': 'bang main apa hari ini', 'color': '#FF7F50'},
          {'from': 'youtube', 'kind': 'chat', 'name': 'Dimas', 'text': 'baru nyampe, udah seru aja', 'badge': 'mod'},
          {'from': 'twitch', 'kind': 'follow', 'name': 'Sari', 'text': 'mulai mengikuti'},
          {'from': 'youtube', 'kind': 'money', 'name': 'Bagas', 'text': 'buat kopi', 'amount': 'Rp20.000'},
        ],
      },
    });
  }

  static Map<String, dynamic> _sampleWeather() {
    final now = DateTime.now();
    int at(int days, int hours) =>
        DateTime(now.year, now.month, now.day + days, hours).millisecondsSinceEpoch ~/ 1000;
    const codes = [2, 2, 3, 61, 63, 80, 3, 2, 1, 0, 0, 1];
    return {
      'main': {'id': 'contoh', 'name': 'Jakarta'},
      'places': {
        'contoh': {
          'offset': now.timeZoneOffset.inSeconds,
          'now': {'temp': 31, 'feels': 35, 'code': 2, 'day': true},
          'hours': [
            for (final (i, code) in codes.indexed)
              {'at': at(0, 13 + i), 'temp': 32 - i ~/ 2, 'code': code, 'day': i < 5, 'rain': i * 7},
          ],
          'days': [
            for (final (i, code) in [2, 61, 95, 3, 1, 0, 80].indexed)
              {'at': at(i, 0), 'code': code, 'min': 24 + i % 2, 'max': 31 + i % 3, 'rain': 20 + i * 9},
          ],
        },
      },
    };
  }

  static Map<String, dynamic> _sampleAgenda() {
    final now = DateTime.now();
    Map<String, dynamic> event(String id, String title, String calendar, DateTime from, int minutes,
            {bool join = false}) =>
        {
          'id': id,
          'title': title,
          'calendar': calendar,
          'start': from.millisecondsSinceEpoch ~/ 1000,
          'end': from.millisecondsSinceEpoch ~/ 1000 + minutes * 60,
          'join': join,
        };
    DateTime at(int days, int hour) => DateTime(now.year, now.month, now.day + days, hour);
    return {
      'calendars': [
        {'id': 'kerja', 'name': 'Kerja', 'color': '#4285F4'},
        {'id': 'pribadi', 'name': 'Pribadi', 'color': '#0B8043'},
      ],
      'events': [
        event('1', 'Rapat mingguan', 'kerja', now.add(const Duration(minutes: 25)), 60, join: true),
        event('2', 'Futsal', 'pribadi', at(1, 19), 120),
        event('3', 'Review desain', 'kerja', at(2, 10), 60, join: true),
        event('4', 'Makan malam keluarga', 'pribadi', at(4, 18), 120),
      ],
    };
  }

  final _all = <String, dynamic>{};
  final icons = <String, ui.Image>{};
  final assets = Assets();

  /// Keras suara 0 sampai 100, berubah beberapa kali per detik. Digambar tanpa menyusun ulang.
  final levels = ValueNotifier<Map<String, dynamic>>(const {});

  /// Selisih jam PC dengan jam di sini. Posisi lagu dihitung dari jam PC.
  int _ahead = 0;

  /// Jam PC sekarang dalam milidetik.
  int get now => DateTime.now().millisecondsSinceEpoch + _ahead;

  void setClock(int host) => _ahead = host - DateTime.now().millisecondsSinceEpoch;

  Map<String, dynamic>? operator [](String kind) =>
      (_all[kind] as Map?)?.cast<String, dynamic>();

  void take(Map<String, dynamic> changes) {
    _all.addAll(changes);
    if (changes['icons'] case final Map raw) unawaited(_decode(raw));
    notifyListeners();
  }

  Future<void> _decode(Map<dynamic, dynamic> raw) async {
    const side = 48;
    for (final MapEntry(key: id, value: text) in raw.entries) {
      if (icons.containsKey(id) || text is! String) continue;
      final pixels = base64Decode(text);
      if (pixels.length != side * side * 4) continue;
      final done = Completer<ui.Image>();
      ui.decodeImageFromPixels(pixels, side, side, ui.PixelFormat.bgra8888, done.complete);
      icons[id as String] = await done.future;
    }
    notifyListeners();
  }

  /// Saat sambungan putus: isinya bisa sudah lewat waktu, jadi jangan dipakai lagi.
  void clear() {
    _all.clear();
    levels.value = const {};
    notifyListeners();
  }
}
