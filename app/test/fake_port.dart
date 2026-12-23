import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:rusdi_deck/editor/draft.dart';
import 'package:rusdi_deck/editor/host_port.dart';

/// PC tiruan: mencatat yang dikirim, dan menjawab seperti PC sungguhan.
class FakePort extends HostPort {
  final sent = <Json>[];
  final folders = StreamController<String>.broadcast();

  /// Jawaban khusus untuk satu tes, menurut pertanyaannya.
  final answers = <String, dynamic>{};

  @override
  Stream<String> get notices => const Stream.empty();

  @override
  Stream<String> get jumps => folders.stream;

  @override
  bool send(Json message) {
    sent.add(message);
    return true;
  }

  @override
  Future<dynamic> ask(String what, [Json more = const {}]) async {
    sent.add({'t': what, ...more});
    return answers[what] ?? _usual(what);
  }

  static dynamic _usual(String what) => switch (what) {
        'list_apps' => [
            {'name': 'Blender', 'path': r'C:\Menu\Blender.lnk'},
            {'name': 'Steam', 'path': r'C:\Menu\Steam.lnk'},
          ],
        'list_windows' => [
            {'name': 'ACValhalla', 'title': 'Assassin\'s Creed Valhalla'},
          ],
        _ => null,
      };

  void arrive() {
    info = {
      'version': '0.1.0',
      'deck': {
        'profiles': [
          {
            'id': 'utama',
            'name': 'Utama',
            'cols': 5,
            'rows': 3,
            'folders': [
              {'id': 'beranda', 'name': 'Beranda', 'tiles': <dynamic>[]},
            ],
          },
        ],
      },
      'sounds': [
        {'file': 'halah nyocot.mp3', 'label': 'halah nyocot'},
      ],
      'devices': <dynamic>[],
      'own_vars': {'skor': 3},
    };
    state = PortState.online;
    notifyListeners();
  }
}

/// Huruf asli Windows, supaya tulisan yang terpotong ketahuan dengan lebar sebenarnya.
Future<void> loadFonts() async {
  Future<ByteData> read(String path) async =>
      ByteData.sublistView(await File(path).readAsBytes());
  final segoe = FontLoader('Segoe UI');
  for (final file in ['segoeui', 'seguisb', 'segoeuib']) {
    segoe.addFont(read('C:/Windows/Fonts/$file.ttf'));
  }
  await segoe.load();
  await (FontLoader('Consolas')..addFont(read('C:/Windows/Fonts/consola.ttf'))).load();
  await (FontLoader('Lucide')..addFont(read('fonts/Lucide.ttf'))).load();
}
