import 'dart:async';

import 'package:flutter/foundation.dart';

import '../tiles/feeds.dart';
import '../tiles/tile_button.dart';

/// Bagian sambungan yang sama di HP dan di jendela PC.
mixin ScreenLink on ChangeNotifier implements TileActions {
  @override
  late final feeds = Feeds()..assets.source = (id) => ask('asset', {'id': id});

  final _asked = <int, Completer<dynamic>>{};
  int _lastAsk = 0;
  Set<String> _seen = const {};

  /// `false` kalau sedang tidak tersambung.
  bool send(Map<String, dynamic> message);

  /// Pertanyaan yang dijawab PC. Jawabannya `null` kalau sambungannya putus.
  Future<dynamic> ask(String what, [Map<String, dynamic> more = const {}]) {
    final id = ++_lastAsk;
    final waiting = _asked[id] = Completer<dynamic>();
    if (!send({'t': what, 'ask': id, ...more})) _asked.remove(id)!.complete(null);
    return waiting.future;
  }

  /// `true` kalau pesannya sudah diurus di sini.
  bool receiveShared(Map<String, dynamic> message) {
    switch (message['t']) {
      case 'feeds':
        if (message['now'] case final int now) feeds.setClock(now);
        feeds.take((message['set'] as Map).cast());
      case 'feed':
        feeds.take({message['name'] as String: message['data']});
      case 'levels':
        feeds.levels.value = (message['set'] as Map).cast();
      case 'answer':
        _asked.remove(message['ask'])?.complete(message['value']);
      default:
        return false;
    }
    return true;
  }

  /// Memberi tahu PC widget mana yang terlihat, supaya sumber lainnya bisa berhenti.
  void see(Set<String> kinds) {
    if (setEquals(kinds, _seen)) return;
    _seen = kinds;
    _tellSeen();
  }

  void _tellSeen() => send({'t': 'see', 'kinds': [..._seen]});

  void linkOpened() {
    feeds.assets.retry();
    if (_seen.isNotEmpty) _tellSeen();
  }

  void linkClosed() {
    final waiting = [..._asked.values];
    _asked.clear();
    for (final answer in waiting) {
      answer.complete(null);
    }
    feeds.clear();
  }

  @override
  void press(String tile, String kind) => send({'t': 'press', 'tile': tile, 'kind': kind});

  @override
  void slide(String tile, double value) => send({'t': 'slide', 'tile': tile, 'value': value});

  @override
  void refresh(String kind) => send({'t': 'refresh', 'kind': kind});

  @override
  void mix(String id, {double? set, bool? mute}) =>
      send({'t': 'mix', 'id': id, 'set': ?set, 'mute': ?mute});

  @override
  void useDevice(String id) => send({'t': 'use_device', 'id': id});

  @override
  void music(String what, [Object? value]) => send({'t': 'music', 'do': what, 'value': ?value});

  @override
  void studio(String what, [Map<String, dynamic> more = const {}]) =>
      send({'t': 'studio', 'do': what, ...more});

  @override
  void discord(String what, [Map<String, dynamic> more = const {}]) =>
      send({'t': 'discord', 'do': what, ...more});

  @override
  void timer(String tile, String what, [int by = 0]) =>
      send({'t': 'timer', 'tile': tile, 'do': what, 'by': by});

  @override
  void todo(String list, String what, [Map<String, dynamic> more = const {}]) =>
      send({'t': 'todo', 'list': list, 'do': what, ...more});

  @override
  void joinEvent(String id) => send({'t': 'join_event', 'id': id});

  void stopSounds() => send({'t': 'stop_sounds'});

  /// Mencari berkas suara di seluruh PC: `{items, noting}`.
  Future<Map<String, dynamic>?> findSounds(String words, {bool all = false}) async =>
      (await ask('find', {'words': words, 'all': all}) as Map?)?.cast();

  void trySound(String id) => send({'t': 'try_found', 'id': id});

  /// Memasukkan hasil pencarian ke Soundboard. Jawabannya nama untuk aksi putar suara.
  Future<String?> keepSound(String id) async => await ask('keep_found', {'id': id}) as String?;
}
