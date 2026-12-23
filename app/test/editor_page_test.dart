import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rusdi_deck/editor/draft.dart';
import 'package:rusdi_deck/editor/fields.dart';
import 'package:rusdi_deck/lucide.dart';
import 'package:rusdi_deck/main_editor.dart';
import 'package:rusdi_deck/theme.dart';
import 'package:rusdi_deck/tiles/icon_catalog.dart';
import 'package:rusdi_deck/tiles/tile_face.dart';

import 'fake_port.dart';

void main() {
  setUpAll(() async {
    // Ukuran tampilan PC dan HP berbeda, dan dipilih sekali saat pertama dibaca.
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    expect(onPhone, isFalse);
    debugDefaultTargetPlatformOverride = null;
    await loadFonts();
  });

  late FakePort port;

  Future<void> open(WidgetTester tester, {Size size = const Size(1320, 790)}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('rusdi/window'), (_) async => null);
    port = FakePort();
    await tester.pumpWidget(EditorApp(port: port));
    port.arrive();
    await tester.pumpAndSettle();
  }

  Finder cell(int x, int y) => find.byKey(ValueKey('kosong $x $y'));
  Json lastDeck() => port.sent.lastWhere((m) => m['t'] == 'save')['deck'];
  List tiles([int profile = 0]) => lastDeck()['profiles'][profile]['folders'][0]['tiles'];
  Future<void> saved(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
  }

  /// Papan terbuka dengan satu grafik CPU di kotak pertama.
  Future<Finder> withChart(WidgetTester tester) async {
    await open(tester);
    await tester.tap(cell(0, 0));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'grafik cpu');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Grafik CPU'));
    await tester.pumpAndSettle();
    return find.byType(TileFace);
  }

  testWidgets('kotak kosong diisi tombol pembuka aplikasi tanpa mengetik', (tester) async {
    await open(tester);
    await tester.tap(cell(3, 1));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Buka aplikasi'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Kembali (Esc)'), findsOneWidget);
    await tester.tap(find.text('Pilih aplikasi'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'ste');
    await tester.pumpAndSettle();
    expect(find.text('Blender'), findsNothing);
    await tester.tap(find.text('Steam'));
    await saved(tester);
    expect((tiles().single['x'], tiles().single['y']), (3, 1));
    expect(tiles().single['triggers']['tap'], [
      {
        'action': 'open',
        'args': {'target': r'C:\Menu\Steam.lnk'}
      }
    ]);
    await tester.tap(find.byTooltip('Kembali (Esc)'));
    await tester.pumpAndSettle();
    expect(find.text('Folder baru'), findsOneWidget);
  });

  testWidgets('suara diputar, ditaruh di folder, dihapus, lalu diurungkan', (tester) async {
    await open(tester);
    await tester.tap(find.text('Soundboard').first);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(TileFace));
    await tester.pumpAndSettle();
    expect(port.sent.last, {'t': 'play_sound', 'file': 'halah nyocot.mp3'});
    await tester.scrollUntilVisible(find.text('Taruh di folder Beranda'), 200,
        scrollable: find.byType(Scrollable).last);
    await tester.tap(find.text('Taruh di folder Beranda'));
    await saved(tester);
    expect(tiles().single['triggers']['down'].single['args'], {'file': 'halah nyocot.mp3'});

    await tester.tap(find.text('Deck'));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    await saved(tester);
    expect(tiles(), isEmpty);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await saved(tester);
    expect(tiles(), hasLength(1));
  });

  testWidgets('hotkey direkam dari keyboard', (tester) async {
    await open(tester);
    await tester.tap(cell(0, 0));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tombol keyboard'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Rekam dari keyboard'));
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.f9);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.f9);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await saved(tester);
    expect(tiles().single['triggers']['tap'].single['args'], {'keys': 'ctrl+f9'});
  });

  testWidgets('widget mengikuti kursor yang bergerak sedikit demi sedikit', (tester) async {
    final face = await withChart(tester);
    final step = tester.getTopLeft(cell(1, 0)) - tester.getTopLeft(cell(0, 0));
    final mouse = await tester.startGesture(tester.getCenter(face), kind: PointerDeviceKind.mouse);
    for (var i = 0; i < 20; i++) {
      await mouse.moveBy(Offset(step.dx * 2 / 20, step.dx / 20));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await mouse.up();
    await saved(tester);
    expect((tiles().single['x'], tiles().single['y']), (2, 1));
  });

  testWidgets('ukuran ditarik dari pojok', (tester) async {
    final face = await withChart(tester);
    final step = tester.getTopLeft(cell(1, 0)) - tester.getTopLeft(cell(0, 0));
    await tester.dragFrom(
        tester.getBottomRight(face) - const Offset(10, 10), Offset(step.dx, step.dx));
    await saved(tester);
    expect((tiles().single['w'], tiles().single['h']), (2, 2));
  });

  testWidgets('terkunci berarti widget dijalankan, bukan diubah', (tester) async {
    await open(tester);
    await tester.tap(cell(0, 0));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Kunci PC'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Kunci').first);
    await tester.pumpAndSettle();
    expect(find.text('Buka kunci'), findsOneWidget);
    await tester.tap(find.byType(TileFace));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Kembali (Esc)'), findsNothing);
    expect(port.sent.last['t'], 'press');
    expect(port.sent.last['kind'], 'tap');
  });

  testWidgets('profil baru punya folder sendiri', (tester) async {
    await open(tester);
    await tester.tap(find.text('Utama'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Profil baru'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), 'Game');
    await tester.tap(find.text('Simpan'));
    await saved(tester);
    expect(find.text('Game'), findsOneWidget);
    expect([for (final p in lastDeck()['profiles']) p['name']], ['Utama', 'Game']);
    expect(tiles(1), isEmpty);
  });

  testWidgets('warna diganti dari pengaturan dan langsung terlihat', (tester) async {
    await open(tester);
    await tester.tap(find.text('Pengaturan'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Warna utama'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '#DB2777');
    await saved(tester);
    expect(tester.element(find.text('Tema')).colors.accent, const Color(0xFFDB2777));
    expect(port.sent.last, {
      't': 'save_look',
      'look': {
        'dark': {'accent': '#DB2777'}
      }
    });
  });

  testWidgets('menu terpilih selebar menunya, dan tombol HP di ujung kanan', (tester) async {
    await open(tester);
    expect(tester.getRect(find.text('Deck')).left, lessThan(60));
    expect(tester.getCenter(find.byTooltip('Belum ada HP tersambung')).dx, greaterThan(1270));
    expect(tester.getCenter(find.byTooltip('Lebar menu')).dx, lessThan(40));
  });

  testWidgets('ikon dipilih dari daftar, tombol hapus aksi rata kanan', (tester) async {
    await open(tester, size: const Size(1900, 1000));
    await tester.tap(cell(3, 1));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Buka aplikasi'));
    await tester.pumpAndSettle();
    final add = tester.getRect(find.text('Jalankan')).right;
    expect(tester.getCenter(find.byTooltip('Hapus aksi')).dx, closeTo(add, 60));
    await tester.tap(find.text('Ikon & latar'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ganti ikon'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'musik');
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Lucide.music).last);
    await saved(tester);
    expect(find.byType(TextField).evaluate().length, greaterThan(0));
    expect(iconNamed(tiles().single['props']['icon']), Lucide.music);
  });

  testWidgets('semua halaman muat di ukuran jendela terkecil', (tester) async {
    await open(tester, size: const Size(1064, 600));
    for (final page in ['Soundboard', 'Otomatis', 'Variabel', 'HP', 'Pengaturan', 'Deck']) {
      await tester.tap(find.text(page).first);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: page);
      final close = find.byTooltip('Tutup (Esc)');
      if (close.evaluate().isNotEmpty) {
        await tester.tap(close);
        await tester.pumpAndSettle();
      }
    }
    await tester.tap(cell(0, 0));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tombol keyboard'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Kembali (Esc)'), findsOneWidget);
  });

  testWidgets('keadaan, tulisan tambahan, dan catatan aksi tersimpan', (tester) async {
    await open(tester);
    await tester.tap(cell(0, 0));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Buka aplikasi'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Tambah tulisan'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bisa berubah'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tambah keadaan'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Tambah catatan'));
    await saved(tester);
    final tile = tiles().single;
    expect(tile['props']['labels'], hasLength(1));
    expect(tile['props']['states'], hasLength(2));
    expect(tile['triggers']['tap'].single['note'], ' ');
    expect(tester.takeException(), isNull);
  });

  testWidgets('aksi dipilih dari jendela pencarian', (tester) async {
    await open(tester);
    await tester.tap(cell(0, 0));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tombol kosong'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('+ Tambah aksi'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'tunggu');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Memberi jeda sebelum aksi berikutnya.'));
    await saved(tester);
    expect(tiles().single['triggers']['tap'], [
      {
        'action': 'wait',
        'args': {'ms': 500}
      }
    ]);
  });

  testWidgets('mode JSON hanya menyimpan isi yang benar', (tester) async {
    final face = await withChart(tester);
    await tester.tap(face);
    await tester.pumpAndSettle();
    await tester.tap(find.text('JSON'));
    await tester.pumpAndSettle();
    port.sent.clear();
    await tester.enterText(find.byType(TextField), '{"kind": "chart", ');
    await tester.pump(const Duration(seconds: 1));
    expect(find.textContaining('Belum disimpan'), findsOneWidget);
    expect(port.sent.where((m) => m['t'] == 'save'), isEmpty);
    await tester.enterText(find.byType(TextField),
        '{"kind": "chart", "props": {"var": "gpu", "label": "GPU"}, "triggers": {}}');
    await saved(tester);
    expect(tiles().single['props'], {'var': 'gpu', 'label': 'GPU'});
  });

  testWidgets('meter lama jadi daftar meter saat ditambah', (tester) async {
    await open(tester);
    await tester.tap(cell(0, 0));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'meter lengkap');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Meter lengkap'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(TileFace));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Tambah meter'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tambah meter'));
    await saved(tester);
    expect([for (final g in tiles().single['props']['gauges']) g['var']],
        ['cpu', 'ram', 'gpu', 'volume']);
  });

  testWidgets('kotak isian setinggi tombol, termasuk di Windows', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      await tester.pumpWidget(MaterialApp(
        theme: appTheme(colorsFor(const {}, Brightness.dark)),
        home: Scaffold(
          body: Column(
            children: [
              TextBox(value: 'CPU', onChanged: (_) {}),
              TextBox(value: '', hint: 'Boleh kosong', onChanged: (_) {}),
            ],
          ),
        ),
      ));
      // Yang diukur kotak yang digambar, karena bidang sentuhnya bisa lebih tinggi.
      final drawn = find.byWidgetPredicate((w) => '${w.runtimeType}' == '_BorderContainer');
      expect([for (final box in drawn.evaluate()) box.size!.height],
          [controlHeight, controlHeight]);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('automation dibuat, pemicunya diganti, dan aksinya tersimpan', (tester) async {
    await open(tester);
    await tester.tap(find.text('Otomatis'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Automation baru'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'Mulai main');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Jam tertentu'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Aplikasi atau game').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Pilih yang sedang terbuka'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ACValhalla'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('+ Tambah aksi'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'pilih menurut');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pilih menurut nilai'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tambah pilihan'));
    await saved(tester);
    final Json made = lastDeck()['automations'].single;
    expect(made['name'], 'Mulai main');
    expect(made['when'], {'kind': 'app', 'name': 'ACValhalla', 'state': 'focus'});
    expect(made['steps'].single['args']['cases'], [
      {'value': '', 'steps': <dynamic>[]}
    ]);
    expect(find.text('ACValhalla sedang dipakai'), findsOneWidget);
  });

  testWidgets('profil dipasangkan dengan aplikasi yang sedang terbuka', (tester) async {
    await open(tester);
    await tester.tap(find.text('Utama').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pindah otomatis menurut aplikasi'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tambah aplikasi'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ACValhalla'));
    await saved(tester);
    expect(lastDeck()['profiles'][0]['apps'], ['ACValhalla']);
    await tester.tap(find.byTooltip('Hapus ACValhalla'));
    await saved(tester);
    expect(lastDeck()['profiles'][0].containsKey('apps'), isFalse);
  });
}
