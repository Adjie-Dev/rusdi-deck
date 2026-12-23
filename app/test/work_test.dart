import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rusdi_deck/editor/board.dart';
import 'package:rusdi_deck/editor/catalog.dart';
import 'package:rusdi_deck/editor/draft.dart';
import 'package:rusdi_deck/editor/live_editors.dart';
import 'package:rusdi_deck/editor/program_fields.dart';
import 'package:rusdi_deck/editor/steps_editor.dart';
import 'package:rusdi_deck/lucide.dart';
import 'package:rusdi_deck/theme.dart';
import 'package:rusdi_deck/tiles/feeds.dart';
import 'package:rusdi_deck/tiles/tile_button.dart';
import 'package:rusdi_deck/tiles/tile_face.dart';
import 'package:rusdi_deck/tiles/timer_face.dart';
import 'package:rusdi_deck/tiles/todo_face.dart';

import 'fake_port.dart';

class _Log implements TileActions {
  final asked = <String>[];

  @override
  void timer(String tile, String what, [int by = 0]) => asked.add('$tile $what $by');

  @override
  void todo(String list, String what, [Map<String, dynamic> more = const {}]) =>
      asked.add([list, what, ...more.values].join(' '));

  @override
  final feeds = Feeds();

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

FacePaint _paint(Map<String, dynamic> props) => FacePaint(
      props: props,
      vars: const {},
      ink: Colors.white,
      fill: Colors.blue,
      colors: AppColors.night,
      inset: 12,
    );

Future<_Log> _show(WidgetTester tester, Map<String, dynamic> feeds,
    {Size size = const Size(120, 120), Map<String, dynamic> props = const {}}) async {
  final log = _Log()..feeds.take(feeds);
  await tester.pumpWidget(MaterialApp(
    theme: appTheme(AppColors.night),
    home: Scaffold(
      body: Center(
        child: SizedBox.fromSize(
          size: size,
          child: feeds.containsKey('todo')
              ? TodoFace(_paint(props), feeds: log.feeds, actions: log)
              : TimerFace(_paint(props), tile: 'a', feeds: log.feeds, actions: log),
        ),
      ),
    ),
  ));
  return log;
}

Future<(FakePort, DeckDraft)> _page(
    WidgetTester tester, Widget Function(FakePort port, DeckDraft draft) body,
    {Map<String, dynamic>? tile}) async {
  tester.view.physicalSize = const Size(1280, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final port = FakePort()..arrive();
  final draft = DeckDraft(onSave: (_) => true)..load(port.info['deck'] as Json);
  if (tile != null) {
    draft.add(tile);
    draft.edit(draft.tileId!);
  }
  await tester.pumpWidget(MaterialApp(
    theme: appTheme(AppColors.night),
    home: Scaffold(
      body: ListenableBuilder(
        listenable: draft,
        builder: (context, _) => SingleChildScrollView(child: body(port, draft)),
      ),
    ),
  ));
  return (port, draft);
}

/// Satu aksi yang bisa diubah, dengan isian terakhirnya.
Future<(FakePort, Json Function())> _step(WidgetTester tester, String action) async {
  var steps = [newStep(action)];
  final (port, _) = await _page(
    tester,
    (port, draft) => StatefulBuilder(
      builder: (context, set) => StepsEditor(
        steps: steps,
        port: port,
        draft: draft,
        onChanged: (next, {merge}) => set(() => steps = next),
      ),
    ),
  );
  return (port, () => (steps.first['args'] as Map).cast<String, dynamic>());
}

void main() {
  test('tulisan waktu', () {
    expect(countdownText(300000), '5:00');
    expect(countdownText(299001), '5:00');
    expect(countdownText(1), '0:01');
    expect(countdownText(3725000), '1:02:05');
    expect(stopwatchText(83450), '1:23,4');
    expect(stopwatchText(3725900), '1:02:05');
  });

  testWidgets('hitung mundur satu kotak: sentuh untuk jalan, tahan untuk mengulang', (tester) async {
    final log = await _show(tester, {'timer': <String, dynamic>{}}, props: {'seconds': 90});
    expect(find.text('1:30'), findsOneWidget);
    await tester.tap(find.byType(TimerFace));
    await tester.longPress(find.byType(TimerFace));
    expect(log.asked, ['a toggle 0', 'a reset 0']);

    log.feeds.take({
      'timer': {
        'a': {'since': log.feeds.now - 30000, 'spent': 0, 'extra': 60000}
      }
    });
    await tester.pump();
    expect(find.text('2:00'), findsOneWidget);
    log.feeds.take({
      'timer': {
        'a': {'spent': 90000, 'extra': 0, 'over': true}
      }
    });
    await tester.pump();
    expect(find.text('Waktunya habis'), findsNothing);
    expect(find.bySemanticsLabel(RegExp('Selesai Waktunya habis')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('stopwatch besar dengan putaran', (tester) async {
    final log = await _show(
      tester,
      {
        'timer': {
          'a': {'spent': 9000, 'extra': 0, 'laps': [1500, 4000]}
        }
      },
      size: const Size(252, 252),
      props: {'style': 'up', 'label': 'Lari'},
    );
    expect(find.text('0:09,0'), findsOneWidget);
    expect(find.text('0:02,5'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Catat putaran'));
    await tester.tap(find.bySemanticsLabel('Lanjutkan Lari'));
    await tester.tap(find.bySemanticsLabel('Ulang dari awal'));
    expect(log.asked, ['a lap 0', 'a toggle 0', 'a reset 0']);
  });

  testWidgets('tugas dicentang, ditambah, dan dibuang', (tester) async {
    final log = await _show(
      tester,
      {
        'todo': {
          'lists': {
            'Belanja': [
              {'id': '1', 'text': 'Sabun', 'done': true},
              {'id': '2', 'text': 'Kopi'},
            ]
          }
        }
      },
      size: const Size(252, 252),
      props: {'list': 'Belanja'},
    );
    expect(tester.getTopLeft(find.text('Kopi')).dy, lessThan(tester.getTopLeft(find.text('Sabun')).dy));
    await tester.tap(find.text('Kopi'));
    await tester.tap(find.text('Buang 1 yang selesai'));
    await tester.tap(find.bySemanticsLabel('Tambah tugas'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '  Gula ');
    await tester.tap(find.text('Tambah'));
    await tester.pumpAndSettle();
    expect(log.asked, ['Belanja toggle 2', 'Belanja tidy', 'Belanja add Gula']);
  });

  testWidgets('tugas satu kotak membuka daftarnya', (tester) async {
    final log = await _show(tester, {
      'todo': {
        'lists': {
          'Tugas': [
            {'id': '1', 'text': 'Balas email'},
          ]
        }
      }
    });
    await tester.tap(find.text('1'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Balas email'));
    expect(log.asked, ['Tugas toggle 1']);
  });

  testWidgets('mode kerja: yang dibuka, lalu semua yang lain ditutup', (tester) async {
    final (_, args) = await _step(tester, 'apps');
    await tester.tap(find.text('Aplikasi'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Blender'));
    await tester.pumpAndSettle();
    expect(find.text('Program yang ditutup'), findsOneWidget);
    await tester.tap(find.text('Semua yang lain'));
    await tester.pumpAndSettle();
    expect(find.text('Program yang ditutup'), findsNothing);
    await tester.tap(find.text('Pilih yang sedang terbuka'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ACValhalla'));
    await tester.pumpAndSettle();
    expect(args(), {
      'open': [r'C:\Menu\Blender.lnk'],
      'others': true,
      'keep': ['ACValhalla'],
    });
    expect(appsSummary(args()), 'Buka 1, tutup yang lain');
    await tester.tap(find.byTooltip('Hapus Blender'));
    await tester.pumpAndSettle();
    expect(args()['open'], isEmpty);
  });

  testWidgets('letak mouse diambil setelah tiga detik', (tester) async {
    final (port, args) = await _step(tester, 'mouse');
    port.answers['mouse_place'] = {'x': 640, 'y': 360};
    expect(find.text('Letak'), findsNothing);
    await tester.tap(find.text('Klik kiri').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pindah ke titik di layar'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ambil letak mouse'));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Arahkan mouse, 2…'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    expect(args(), {'do': 'move', 'x': 640, 'y': 360});
  });

  testWidgets('isi HTTP hanya muncul kalau caranya mengirim isi', (tester) async {
    final (_, args) = await _step(tester, 'http');
    expect(find.text('Isi'), findsNothing);
    await tester.tap(find.text('GET').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('POST'));
    await tester.pumpAndSettle();
    expect(find.text('Isi'), findsOneWidget);
    expect(args()['method'], 'POST');
  });

  testWidgets('lama hitung mundur dan tugas baru dari PC', (tester) async {
    final (_, draft) = await _page(
      tester,
      (port, draft) => TimerEditor(draft: draft, port: port),
      tile: {'kind': 'timer'},
    );
    Finder box(String name) => find.descendant(
        of: find.ancestor(of: find.text(name), matching: find.byType(Column)).first,
        matching: find.byType(TextField));
    await tester.enterText(box('Menit'), '25');
    await tester.enterText(box('Detik'), '30');
    expect(draft.tile!['props']['seconds'], 1530);
    await tester.pump(const Duration(seconds: 1));

    final (port, _) = await _page(
      tester,
      (port, draft) => TodoEditor(draft: draft, port: port),
      tile: {'kind': 'todo'},
    );
    await tester.enterText(find.byType(TextField).last, 'Kirim faktur');
    await tester.tap(find.text('Tambah'));
    expect(port.sent.last, {'t': 'todo', 'list': 'Tugas', 'do': 'add', 'text': 'Kirim faktur'});
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('semua widget siap pakai bisa digambar', (tester) async {
    for (final preset in presets['Kerja dan alat']!) {
      await tester.pumpWidget(MaterialApp(
        theme: appTheme(AppColors.night),
        home: SizedBox(
          width: 252,
          height: 252,
          child: TileFace(
            tile: faceOf({'id': 'x', 'x': 0, 'y': 0, 'w': 1, 'h': 1, 'props': {}, ...preset.tile}),
            cell: 252,
            feeds: Feeds.sample(),
          ),
        ),
      ));
      expect(tester.takeException(), isNull, reason: preset.name);
    }
    expect(Lucide.sunDim.codePoint, 0xe299);
  });
}
