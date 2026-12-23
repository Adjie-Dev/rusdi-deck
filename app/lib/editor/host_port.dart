import 'dart:async';

import 'package:flutter/foundation.dart';

import '../net/screen_link.dart';
import 'catalog.dart';
import 'draft.dart';

enum PortState { connecting, online, offline, denied }

/// Nilai PC dan suara yang sedang berbunyi. Terpisah karena berubah beberapa kali per detik.
class Live extends ChangeNotifier {
  Json vars = sampleVars;
  Set<String> playing = const {};

  void take(Json changes) {
    vars = {...vars, ...changes};
    notifyListeners();
  }

  void sound(String tile, {required bool on}) {
    playing = on ? {...playing, tile} : ({...playing}..remove(tile));
    notifyListeners();
  }

  void silence() {
    playing = const {};
    notifyListeners();
  }
}

/// Yang dibutuhkan editor dari PC. Dipisah dari sambungannya supaya tampilan bisa diuji.
abstract class HostPort extends ChangeNotifier with ScreenLink {
  static const _lookAfter = Duration(milliseconds: 250);

  PortState state = PortState.connecting;
  Json info = const {};
  final live = Live();

  Json? _nextLook;
  Timer? _lookTimer;

  /// Pesan untuk pengguna, misalnya aksi yang gagal.
  Stream<String> get notices;

  /// Folder yang diminta dibuka oleh aksi yang dijalankan dari sini.
  Stream<String> get jumps;

  List<Json> get sounds => (info['sounds'] as List? ?? const []).cast<Json>();
  List<Json> get devices => (info['devices'] as List? ?? const []).cast<Json>();
  List<Json> _assets(String kind) => [
        for (final Json a in info['assets'] as List? ?? const []) if (a['kind'] == kind) a,
      ];

  /// Gambar dan huruf milik pengguna: `{id, name}`.
  List<Json> get pictures => _assets('image');
  List<Json> get fonts => _assets('font');

  Json get ownVars => (info['own_vars'] as Map? ?? const {}).cast();
  Json get look => _nextLook ?? (info['look'] as Map? ?? const {}).cast();

  /// Langsung terlihat, sedangkan penyimpanannya menunggu geseran warna berhenti.
  void setLook(Json next) {
    _nextLook = next;
    _lookTimer?.cancel();
    _lookTimer = Timer(_lookAfter, () {
      info = {...info, 'look': next};
      _nextLook = null;
      send({'t': 'save_look', 'look': next});
    });
    notifyListeners();
  }
}
