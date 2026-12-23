import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rusdi_deck/editor/draft.dart';
import 'package:rusdi_deck/editor/file_drop.dart';
import 'package:rusdi_deck/editor/share_profile.dart';
import 'package:rusdi_deck/main_editor.dart';
import 'package:rusdi_deck/model/deck.dart';
import 'package:rusdi_deck/theme.dart';
import 'package:rusdi_deck/tiles/assets.dart';
import 'package:rusdi_deck/tiles/template.dart';
import 'package:rusdi_deck/tiles/tile_face.dart';

import 'fake_port.dart';

const _picture = 'a1b2c3d4e5f60718.png';

/// PNG 1x1 berwarna.
const _png = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==';

Json _tile(String id, int x, int y, [Json props = const {}]) => {
      'id': id,
      'kind': 'button',
      'x': x,
      'y': y,
      'w': 1,
      'h': 1,
      'props': {...props},
      'triggers': <String, dynamic>{},
    };

Json _deck(List<Json> tiles) => {
      'profiles': [
        {
          'id': 'utama',
          'name': 'Utama',
          'cols': 5,
          'rows': 3,
          'folders': [
            {'id': 'beranda', 'name': 'Beranda', 'tiles': tiles},
          ],
        },
      ],
    };

void main() {
  late DeckDraft draft;
  DeckDraft withTiles(List<Json> tiles) {
    draft = DeckDraft(onSave: (_) => true);
    addTearDown(draft.dispose);
    return draft..load(_deck(tiles));
  }

  List<(int, int)> spots() => [for (final t in draft.tiles) (t['x'], t['y'])];

  group('memilih banyak', () {
    test('Ctrl+klik menambah dan mengurangi pilihan', () {
      withTiles([_tile('a', 0, 0), _tile('b', 1, 0)])
        ..select('a')
        ..toggle('b');
      expect(draft.chosen, {'a', 'b'});
      draft.toggle('a');
      expect(draft.chosen, {'b'});
      expect(draft.tileId, 'b');
      draft.chooseAll();
      expect(draft.chosen, {'a', 'b'});
      draft.select(null);
      expect(draft.chosen, isEmpty);
    });

    test('bergeser bersama, dan diam kalau salah satunya tidak muat', () {
      withTiles([_tile('a', 0, 0), _tile('b', 1, 0), _tile('c', 4, 0)]).chooseAll(['a', 'b']);
      expect(draft.shift(1, 1), isTrue);
      expect(spots(), [(1, 1), (2, 1), (4, 0)]);
      expect(draft.shift(2, -1), isFalse, reason: 'b mendarat di atas c');
      expect(draft.shift(3, 0), isFalse, reason: 'keluar dari grid');
      expect(spots(), [(1, 1), (2, 1), (4, 0)]);
      draft.undo();
      expect(spots(), [(0, 0), (1, 0), (4, 0)]);
    });

    test('dihapus dan diwarnai sekaligus', () {
      withTiles([_tile('a', 0, 0), _tile('b', 1, 0), _tile('c', 2, 0)])
        ..chooseAll(['a', 'c'])
        ..paintChosen('color', '#22C55E');
      expect([for (final t in draft.tiles) t['props']['color']], ['#22C55E', null, '#22C55E']);
      draft.removeChosen();
      expect([for (final t in draft.tiles) t['id']], ['b']);
      expect(draft.chosen, isEmpty);
    });
  });

  group('salin dan tempel', () {
    test('susunannya tetap, dan id-nya baru', () {
      withTiles([_tile('a', 0, 0), _tile('b', 1, 1)]).chooseAll();
      final clip = DeckDraft.clipOf(draft.copy())!;
      draft.selectCell(3, 1);
      expect(draft.paste(clip), 0);
      expect(spots(), [(0, 0), (1, 1), (3, 1), (4, 2)]);
      expect({for (final t in draft.tiles) t['id']}, hasLength(4));
      expect(draft.chosenTiles.map((t) => t['x']), [3, 4]);
    });

    test('yang tidak kebagian tempat dilaporkan', () {
      withTiles([for (var i = 0; i < 14; i++) _tile('t$i', i % 5, i ~/ 5)]).chooseAll(['t0', 't1']);
      expect(draft.paste(DeckDraft.clipOf(draft.copy())!), 1);
      expect(draft.tiles, hasLength(15));
    });

    test('teks lain di papan klip diabaikan', () {
      expect(DeckDraft.clipOf('halah nyocot'), isNull);
      expect(DeckDraft.clipOf('{"rusdi_deck_widgets": 3}'), isNull);
      expect(DeckDraft.clipOf(null), isNull);
    });

    test('tempel rupa tidak menyentuh tulisan dan aksinya', () {
      withTiles([
        _tile('a', 0, 0, {'label': 'Rekam', 'color': '#EF4444', 'bold': false}),
        _tile('b', 1, 0, {'label': 'Musik', 'border': '#FFFFFF'}),
      ]).select('b');
      draft.pasteStyle([draft.tiles.first]);
      expect(draft.tiles.last['props'], {'label': 'Musik', 'color': '#EF4444', 'bold': false});
    });
  });

  group('warna deck', () {
    test('dipakai di widget, dan namanya boleh dihapus tanpa mengubah tampilan', () {
      withTiles([
        _tile('a', 0, 0, {'color': r'$Utama', 'label': r'$Utama'}),
        _tile('b', 1, 0, {'color': r'$Lain'}),
      ])
        ..setColor('Utama', '#22C55E')
        ..setColor('Lain', '#EF4444')
        ..removeColor('Utama');
      expect(draft.colors, {'Lain': '#EF4444'});
      expect(draft.tiles.first['props'], {'color': '#22C55E', 'label': r'$Utama'});
      expect(draft.tiles.last['props']['color'], r'$Lain');
    });

    test('HP menerima warna aslinya', () {
      final deck = Deck.fromJson({
        ..._deck([
          _tile('a', 0, 0, {
            'color': r'$Utama',
            'states': [
              {'var': 'bisu', 'color': r'$Hilang'}
            ],
          })
        ]),
        'colors': {'Utama': '#22C55E'},
      });
      final props = deck.profiles.single.folders.single.tiles.single.props;
      expect(props['color'], '#22C55E');
      expect(props['states'], [
        {'var': 'bisu', 'color': null}
      ]);
    });
  });

  test('batas warna tertinggi yang terlewati yang dipakai, apa pun urutannya', () {
    const zones = [
      {'from': 90, 'color': '#EF4444'},
      {'from': 70, 'color': '#F59E0B'},
      {'from': null, 'color': '#FFFFFF'},
    ];
    expect(zoneColor(zones, 69), isNull);
    expect(zoneColor(zones, 70), parseColor('#F59E0B'));
    expect(zoneColor(zones, 95), parseColor('#EF4444'));
    expect(zoneColor(zones, null), isNull);
    expect(zoneColor(null, 95), isNull);
  });

  group('profil ke berkas', () {
    test('membawa script dan warna yang dipakai saja, lalu masuk dengan id baru', () {
      withTiles([
        _tile('a', 0, 0, {'color': r'$Utama'})
          ..['triggers'] = {
            'down': [
              {
                'action': 'script',
                'args': {'id': 's1'}
              },
              {
                'action': 'go',
                'args': {'folder': 'beranda'}
              },
            ],
          },
      ])
        ..setColor('Utama', '#22C55E')
        ..setColor('Lain', '#EF4444');
      draft.addRoutine('scripts', {'name': 'Mulai kerja', 'steps': <dynamic>[]});
      draft.addRoutine('scripts', {'name': 'Tidak dipakai', 'steps': <dynamic>[]});
      final used = draft.routines('scripts').first['id'] as String;
      draft.tiles.single['triggers']['down'][0]['args']['id'] = used;

      final shared = draft.exportProfile();
      expect([for (final s in shared['scripts']) s['name']], ['Mulai kerja']);
      expect(shared['colors'], {'Utama': '#22C55E'});

      draft.importProfile(jsonDecode(jsonEncode(shared)));
      expect(draft.profiles, hasLength(2));
      expect(draft.profile['id'], isNot('utama'));
      final steps = draft.tiles.single['triggers']['down'];
      final script = draft.routines('scripts').last;
      expect(script['name'], 'Mulai kerja');
      expect(script['id'], isNot(used));
      expect(steps[0]['args']['id'], script['id']);
      expect(steps[1]['args']['folder'], draft.folder['id']);
      expect(draft.folder['id'], isNot('beranda'));
    });

    test('semua yang bisa dijalankannya terlihat, termasuk yang di dalam cabang', () {
      expect(
        runsIn({
          'profile': {
            'steps': [
              {
                'action': 'if',
                'args': {
                  'then': [
                    {
                      'action': 'command',
                      'args': {'line': 'ipconfig /flushdns'}
                    }
                  ],
                },
              },
              {
                'action': 'open',
                'args': {'target': 'https://kick.com'}
              },
              {
                'action': 'sound',
                'args': {'file': 'halah nyocot.mp3'}
              },
            ],
          },
          'scripts': [
            {
              'steps': [
                {
                  'action': 'power',
                  'args': {'do': 'shutdown'}
                }
              ]
            }
          ],
        }),
        ['Perintah: ipconfig /flushdns', 'Buka: https://kick.com', 'Daya PC: shutdown'],
      );
    });
  });

  test('jenis berkas yang diseret dikenali dari akhirannya', () {
    expect(kindOf(r'D:\Foto\Kucing.JPG'), Dropped.picture);
    expect(kindOf(r'D:\Musik\halah nyocot.mp3'), Dropped.sound);
    expect(kindOf(r'D:\Huruf\Inter.ttf'), Dropped.font);
    expect(kindOf(r'D:\Kerja.rusdi'), Dropped.profile);
    expect(kindOf(r'D:\Proyek'), Dropped.other);
    expect(nameOf(r'C:\Menu\OBS Studio.lnk'), 'OBS Studio');
  });

  group('gambar sendiri', () {
    test('diambil sekali, dan yang gagal dicoba lagi setelah tersambung', () async {
      final asked = <String>[];
      var online = false;
      final assets = Assets()
        ..source = (id) async {
          asked.add(id);
          return online ? _png : null;
        };
      expect(assets.image(_picture), isNull);
      await pumpEventQueue();
      expect(assets.image(_picture), isNull);
      expect(asked, hasLength(1));
      online = true;
      assets.retry();
      assets.image(_picture);
      await pumpEventQueue();
      expect(assets.image(_picture), isNotNull);
      assets.retry();
      assets.image(_picture);
      expect(asked, hasLength(2));
    });

    test('ikon bawaan dan huruf tidak dianggap gambar', () {
      expect(Assets.isImage('music'), isFalse);
      expect(Assets.isImage('a1b2.ttf'), isFalse);
      expect(Assets.isImage(null), isFalse);
      expect(Assets.isImage(_picture), isTrue);
    });
  });

  group('di jendela PC', () {
    late FakePort port;
    String? clipboard;

    setUpAll(() async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      expect(onPhone, isFalse);
      debugDefaultTargetPlatformOverride = null;
      await loadFonts();
    });

    Future<void> open(WidgetTester tester, {List<Json> tiles = const []}) async {
      tester.view.physicalSize = const Size(1320, 790);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(const MethodChannel('rusdi/window'), (_) async => null);
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') clipboard = call.arguments['text'];
        return call.method == 'Clipboard.getData' ? {'text': clipboard} : null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));
      port = FakePort()
        ..answers.addAll({
          'asset': _png,
          'add_assets': [
            {'id': _picture, 'name': 'Kucing', 'kind': 'image'}
          ],
          'keep_path': r'D:\Musik\halah nyocot.mp3',
          'app_icon': _picture,
        });
      await tester.pumpWidget(EditorApp(port: port));
      port.arrive();
      port.info = {
        ...port.info,
        'deck': _deck(tiles),
        'assets': [
          {'id': _picture, 'name': 'Kucing', 'kind': 'image'}
        ],
      };
      port.live.take(const {});
      port.setLook(const {});
      await tester.pumpAndSettle();
    }

    Finder cell(int x, int y) => find.byKey(ValueKey('kosong $x $y'));
    Finder tileOf(String id) => find.byKey(ValueKey<dynamic>(id));
    List saved() =>
        port.sent.lastWhere((m) => m['t'] == 'save')['deck']['profiles'][0]['folders'][0]['tiles'];
    Future<void> wait(WidgetTester tester) async {
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
    }

    Future<void> drop(WidgetTester tester, Offset at, List<String> paths) async {
      for (final event in ['drag_over', 'dropped']) {
        await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
          'rusdi/window',
          const StandardMethodCodec()
              .encodeMethodCall(MethodCall(event, {'x': at.dx, 'y': at.dy, 'paths': paths})),
          (_) {},
        );
        await tester.pump();
      }
      await wait(tester);
    }

    testWidgets('berkas dari Explorer jadi tombol sesuai jenisnya', (tester) async {
      await open(tester);
      await drop(tester, tester.getCenter(cell(2, 1)), [
        r'D:\Musik\halah nyocot.mp3',
        r'C:\Menu\OBS Studio.lnk',
        r'D:\Foto\Kucing.jpg',
      ]);
      final tiles = saved();
      expect((tiles[0]['x'], tiles[0]['y']), (2, 1));
      expect(tiles[0]['triggers']['down'][0]['args'], {'file': r'D:\Musik\halah nyocot.mp3'});
      expect(tiles[0]['props']['label'], 'halah nyocot');
      expect(tiles[1]['props'], {'label': 'OBS Studio', 'icon': _picture});
      expect(tiles[1]['triggers']['tap'][0]['args'], {'target': r'C:\Menu\OBS Studio.lnk'});
      expect(tiles[2]['props'], {'image': _picture});
    });

    testWidgets('gambar yang dilepas di atas widget jadi latarnya', (tester) async {
      await open(tester, tiles: [
        _tile('a', 1, 1, {'label': 'Kerja'})
      ]);
      await drop(tester, tester.getCenter(cell(1, 1)), [r'D:\Foto\Kucing.jpg']);
      expect(saved().single['props'], {'label': 'Kerja', 'image': _picture});
      final boxes = tester.widgetList<DecoratedBox>(
          find.descendant(of: find.byType(TileFace), matching: find.byType(DecoratedBox)));
      expect(boxes.where((b) => (b.decoration as BoxDecoration).image != null), hasLength(1));
    });

    testWidgets('dua widget dipilih, disalin, lalu ditempel dengan keyboard', (tester) async {
      await open(tester, tiles: [_tile('a', 0, 0), _tile('b', 1, 0)]);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
      await tester.pumpAndSettle();
      expect(find.text('2 widget dipilih'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await wait(tester);
      expect(saved(), hasLength(4));
      await tester.sendKeyEvent(LogicalKeyboardKey.delete);
      await wait(tester);
      expect(saved(), hasLength(2));
    });

    testWidgets('yang dipilih diseret bersama', (tester) async {
      await open(tester, tiles: [_tile('a', 0, 0), _tile('b', 1, 0)]);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.tap(tileOf('a'));
      await tester.tap(tileOf('b'));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      final step = tester.getCenter(cell(1, 0)) - tester.getCenter(cell(0, 0));
      final drag = await tester.startGesture(tester.getCenter(tileOf('b')),
          kind: PointerDeviceKind.mouse);
      await drag.moveBy(const Offset(0, 30));
      await drag.moveBy(Offset(0, step.dx));
      await tester.pump();
      await drag.up();
      await wait(tester);
      expect([for (final t in saved()) (t['x'], t['y'])], [(0, 1), (1, 1)]);
    });

    testWidgets('warna disimpan jadi warna deck dan ikut berubah di semua widget', (tester) async {
      await open(tester, tiles: [
        _tile('a', 0, 0, {'label': 'Kerja', 'color': r'$Utama'}),
        _tile('b', 1, 0, {'label': 'Game', 'color': '#EF4444'}),
      ]);
      await tester.tap(tileOf('b'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ikon & latar'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('#EF4444'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Simpan warna ini'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField).last, 'Utama');
      await tester.tap(find.text('Simpan'));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextField, '#EF4444').last, '#22C55E');
      await wait(tester);
      expect(port.sent.last['deck']['colors'], {'Utama': '#22C55E'});
      expect([for (final t in saved()) t['props']['color']], [r'$Utama', r'$Utama']);
    });

    testWidgets('gambar dipilih dari galeri untuk ikon', (tester) async {
      await open(tester, tiles: [_tile('a', 0, 0, {'label': 'Kerja'})]);
      await tester.tap(tileOf('a'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ikon & latar'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Pilih ikon'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Gambar sendiri'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Kucing'));
      await wait(tester);
      expect(saved().single['props']['icon'], _picture);
    });

    testWidgets('cadangan ditampilkan dan dikembalikan setelah ditanya', (tester) async {
      await open(tester);
      port.answers.addAll({
        'list_backups': {
          'dir': r'D:\OneDrive\Rusdi Deck',
          'items': [
            {'name': '2026-12-22.json', 'at': 1766391000, 'profiles': 2, 'tiles': 14}
          ],
        },
        'restore': true,
      });
      await tester.tap(find.text('Pengaturan'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cadangan'));
      await tester.pumpAndSettle();
      expect(find.text(r'D:\OneDrive\Rusdi Deck'), findsOneWidget);
      expect(find.text('2 profil, 14 widget'), findsOneWidget);
      await tester.tap(find.text('Kembalikan'));
      await tester.pumpAndSettle();
      expect(port.sent.where((m) => m['t'] == 'restore'), isEmpty);
      await tester.tap(find.text('Kembalikan').last);
      await tester.pumpAndSettle();
      expect(port.sent.where((m) => m['t'] == 'restore').single['name'], '2026-12-22.json');
    });

    testWidgets('profil dari berkas baru masuk setelah isinya diperlihatkan', (tester) async {
      await open(tester);
      port.answers['import'] = {
        'profile': {
          'id': 'p',
          'name': 'Live',
          'cols': 4,
          'rows': 2,
          'folders': [
            {
              'id': 'f',
              'name': 'Beranda',
              'tiles': [
                _tile('a', 0, 0, {'label': 'Mulai'})
                  ..['triggers'] = {
                    'tap': [
                      {
                        'action': 'command',
                        'args': {'line': 'ipconfig /flushdns'}
                      }
                    ],
                  },
              ],
            },
          ],
        },
      };
      await drop(tester, tester.getCenter(cell(0, 0)), [r'D:\Live.rusdi']);
      expect(find.text('Perintah: ipconfig /flushdns'), findsOneWidget);
      expect(port.sent.where((m) => m['t'] == 'save'), isEmpty);
      await tester.tap(find.text('Ambil profil'));
      await wait(tester);
      final profiles = port.sent.last['deck']['profiles'] as List;
      expect([for (final p in profiles) p['name']], ['Utama', 'Live']);
    });
  });
}
