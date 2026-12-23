import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rusdi_deck/editor/catalog.dart';
import 'package:rusdi_deck/editor/draft.dart';
import 'package:rusdi_deck/editor/hotkeys.dart';
import 'package:rusdi_deck/tiles/icon_catalog.dart';

Json starter() => {
      'profiles': [
        {
          'id': 'utama',
          'name': 'Utama',
          'cols': 3,
          'rows': 2,
          'folders': [
            {
              'id': 'beranda',
              'name': 'Beranda',
              'tiles': [
                {
                  'id': 'berkas',
                  'kind': 'button',
                  'x': 0,
                  'y': 0,
                  'w': 1,
                  'h': 1,
                  'props': {'label': 'Berkas'},
                  'triggers': <String, dynamic>{},
                },
                {
                  'id': 'musik',
                  'kind': 'button',
                  'x': 1,
                  'y': 0,
                  'w': 1,
                  'h': 1,
                  'props': {'label': 'Musik'},
                  'triggers': <String, dynamic>{},
                },
              ],
            },
          ],
        },
      ],
    };

void main() {
  late List<Json> saved;
  late DeckDraft draft;
  late bool online;

  setUp(() {
    saved = [];
    online = true;
    draft = DeckDraft(onSave: (deck) {
      if (online) saved.add(deck);
      return online;
    })
      ..load(starter());
  });
  tearDown(() => draft.dispose());

  Json tileNamed(String id) => draft.tiles.firstWhere((t) => t['id'] == id);

  test('pindah, tukar, dan tolak tumpukan', () {
    expect(draft.move('berkas', 2, 1), isTrue);
    expect((tileNamed('berkas')['x'], tileNamed('berkas')['y']), (2, 1));
    expect(draft.move('berkas', 1, 0), isTrue);
    expect((tileNamed('musik')['x'], tileNamed('musik')['y']), (2, 1));
    expect(draft.resize('berkas', 2, 1), isTrue);
    expect(draft.move('musik', 1, 0), isFalse);
    expect(draft.move('berkas', 2, 0), isFalse);
    expect(draft.resize('berkas', 2, 2), isFalse);
  });

  test('tombol baru masuk ke kotak terpilih, lalu tempat kosong', () {
    draft.selectCell(2, 1);
    expect(draft.add({'kind': 'clock'}, w: 2), isTrue);
    expect([for (final k in ['x', 'y', 'w', 'h']) draft.tile![k]], [2, 1, 1, 1]);
    expect(draft.add({'kind': 'clock'}, w: 2), isTrue);
    expect([for (final k in ['x', 'y', 'w', 'h']) draft.tile![k]], [0, 1, 2, 1]);
    expect(draft.add(const {}), isTrue);
    expect(draft.add(const {}), isFalse);
  });

  test('mengetik jadi satu langkah urungkan', () {
    draft.select('berkas');
    for (final text in ['H', 'Ha', 'Halo']) {
      draft.setProp('label', text);
    }
    draft.setProp('color', '#C8452F');
    draft.undo();
    expect(draft.tile!['props'], {'label': 'Halo'});
    draft.undo();
    expect(draft.tile!['props'], {'label': 'Berkas'});
    expect(draft.canUndo, isFalse);
  });

  test('tersimpan sekali, dan kiriman lama dari PC tidak menimpa', () {
    draft.select('berkas');
    draft.setProp('label', 'Dokumen');
    draft.load(starter());
    expect(draft.tile!['props']['label'], 'Dokumen');
    draft.flush();
    expect(saved, hasLength(1));
    draft.flush();
    expect(saved, hasLength(1));
  });

  test('perubahan ditahan selama PC tidak bisa dihubungi', () {
    online = false;
    draft.select('berkas');
    draft.setProp('label', 'Dokumen');
    draft.flush();
    draft.load(starter());
    expect(draft.saving, isTrue);
    expect(draft.tile!['props']['label'], 'Dokumen');
    online = true;
    draft.flush();
    expect(draft.saving, isFalse);
    expect(saved, hasLength(1));
  });

  test('salinan tidak berbagi isi dengan aslinya', () {
    expect(draft.duplicate('berkas'), isTrue);
    draft.setProp('label', 'Salinan');
    expect(tileNamed('berkas')['props']['label'], 'Berkas');
  });

  test('folder dihapus beserta isinya, minimal satu tersisa', () {
    final game = draft.addFolder('Game');
    draft.addFolder('Valorant', parent: game);
    expect(draft.removeFolder(game), isTrue);
    expect([for (final f in draft.folders) f['id']], ['beranda']);
    expect(draft.removeFolder('beranda'), isFalse);
  });

  test('grid tidak memotong tombol', () {
    expect(draft.setGrid(1, 2), contains('Beranda'));
    expect(draft.setGrid(13, 2), isNotNull);
    expect(draft.setGrid(2, 1), isNull);
    expect((draft.cols, draft.rows), (2, 1));
  });

  test('profil berdiri sendiri, minimal satu tersisa', () {
    draft.addProfile('Game');
    expect(draft.folder['name'], 'Beranda');
    expect(draft.tiles, isEmpty);
    expect((draft.cols, draft.rows), (3, 2));
    draft.openFolder('beranda');
    expect(draft.profile['id'], 'utama');
    draft.openProfile(draft.profiles.last['id']);
    expect(draft.removeProfile(), isTrue);
    expect(draft.removeProfile(), isFalse);
    expect(draft.tiles, hasLength(2));
  });

  test('folder awal bisa diganti', () {
    final game = draft.addFolder('Game');
    draft.makeFirst(game);
    expect([for (final f in draft.folders) f['name']], ['Game', 'Beranda']);
  });

  test('nama tombol keyboard', () {
    expect(
      comboOf([
        PhysicalKeyboardKey.keyM,
        PhysicalKeyboardKey.shiftRight,
        PhysicalKeyboardKey.controlLeft,
      ]),
      'ctrl+shift+m',
    );
    expect(keyName(PhysicalKeyboardKey.digit0), '0');
    expect(keyName(PhysicalKeyboardKey.digit1), '1');
    expect(keyName(PhysicalKeyboardKey.f12), 'f12');
    expect(keyName(PhysicalKeyboardKey.f13), 'f13');
    expect(keyName(PhysicalKeyboardKey.f24), 'f24');
    expect(keyName(PhysicalKeyboardKey.numpad0), 'num0');
    expect(keyName(PhysicalKeyboardKey.numpad9), 'num9');
  });

  test('tombol siap pakai hanya memakai aksi dan ikon yang ada', () {
    for (final preset in presets.values.expand((p) => p)) {
      final props = preset.tile['props'] as Map? ?? const {};
      if (props['icon'] != null) expect(iconNamed(props['icon']), isNotNull, reason: preset.name);
      for (final List steps in (preset.tile['triggers'] as Map? ?? const {}).values) {
        for (final step in steps) {
          expect(actionCatalog, contains(step['action']), reason: preset.name);
        }
      }
    }
  });
}
