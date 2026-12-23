import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rusdi_deck/editor/draft.dart';
import 'package:rusdi_deck/editor/live_editors.dart';
import 'package:rusdi_deck/theme.dart';
import 'package:rusdi_deck/tiles/feeds.dart';
import 'package:rusdi_deck/tiles/lyrics_face.dart';
import 'package:rusdi_deck/tiles/music_face.dart';
import 'package:rusdi_deck/tiles/tile_button.dart';
import 'package:rusdi_deck/tiles/tile_face.dart';
import 'package:rusdi_deck/tiles/weather_face.dart';

import 'fake_port.dart';

class _Log implements TileActions {
  final asked = <(String, Object?)>[];

  @override
  void music(String what, [Object? value]) => asked.add((what, value));

  @override
  final feeds = Feeds();

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

Map<String, dynamic> _song([Map<String, dynamic> more = const {}]) => {
      'app': 'Spotify',
      'title': 'Kangen',
      'artist': 'Dewa 19',
      'playing': false,
      'position': 84000,
      'length': 300000,
      'can': {'next': true, 'previous': false, 'seek': true, 'shuffle': true, 'repeat': true},
      'repeat': 'none',
      'apps': [
        {'id': 'Spotify.exe', 'name': 'Spotify', 'playing': false},
      ],
      ...more,
    };

Future<void> _show(
  WidgetTester tester,
  Widget Function(FacePaint paint) face, {
  Size size = const Size(252, 252),
  Map<String, dynamic> props = const {},
}) =>
    tester.pumpWidget(MaterialApp(
      theme: appTheme(AppColors.night),
      home: Scaffold(
        body: Center(
          child: SizedBox.fromSize(
            size: size,
            child: face(FacePaint(
              props: props,
              vars: const {},
              ink: Colors.white,
              fill: Colors.blue,
              colors: AppColors.night,
              inset: 12,
            )),
          ),
        ),
      ),
    ));

void main() {
  setUpAll(loadFonts);

  group('pemutar musik', () {
    test('posisi dihitung dari jam PC', () {
      expect(songPosition({'start': 1000, 'length': 5000}, 3500), 2500);
      expect(songPosition({'start': 1000, 'length': 5000}, 99000), 5000);
      expect(songPosition({'start': 9000, 'length': 5000}, 3500), 0);
      expect(songPosition({'position': 1200, 'length': 5000}, 99000), 1200);
      expect(songPosition({'start': 0, 'length': 0}, 99000), 99000);
      expect([songTime(205000), songTime(3729000), songTime(900)], ['3:25', '1:02:09', '0:00']);
      final feeds = Feeds()..setClock(DateTime.now().millisecondsSinceEpoch + 60000);
      expect(feeds.now - DateTime.now().millisecondsSinceEpoch, closeTo(60000, 200));
    });

    testWidgets('tombolnya mengirim perintah, yang tidak didukung diam', (tester) async {
      final log = _Log()..feeds.take({'music': _song()});
      await _show(tester, (paint) => MusicFace(paint, feeds: log.feeds, actions: log));
      expect(find.text('Kangen'), findsOneWidget);
      expect(find.text('1:24'), findsOneWidget);
      for (final name in ['Putar', 'Lagu berikutnya', 'Lagu sebelumnya', 'Acak', 'Ulangi']) {
        await tester.tap(find.bySemanticsLabel(name));
      }
      expect(log.asked, [('toggle', null), ('next', null), ('shuffle', null), ('repeat', null)]);

      log.feeds.take({'music': _song({'playing': true, 'start': log.feeds.now - 84000})});
      await tester.pump();
      expect(find.bySemanticsLabel('Jeda'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('bilah waktu bisa digeser', (tester) async {
      final log = _Log()..feeds.take({'music': _song()});
      await _show(tester, (paint) => MusicFace(paint, feeds: log.feeds, actions: log));
      final bar = tester.getRect(find.byType(FractionallySizedBox));
      final whole = bar.width / 0.28;
      final hand = await tester.startGesture(bar.centerLeft + const Offset(2, 0));
      await hand.moveBy(Offset(whole / 4, 0));
      await hand.moveBy(Offset(whole / 4, 0));
      await hand.up();
      final (what, seconds) = log.asked.single;
      expect(what, 'seek');
      expect(seconds, closeTo(150, 6));
      await tester.pump(const Duration(seconds: 2));
      expect(find.text('1:24'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('aplikasinya bisa dipilih kalau lebih dari satu', (tester) async {
      final log = _Log()
        ..feeds.take({
          'music': _song({
            'apps': [
              {'id': 'Spotify.exe', 'name': 'Spotify', 'playing': false},
              {'id': 'MSEdge', 'name': 'Edge', 'playing': true},
            ],
          }),
        });
      await _show(tester, (paint) => MusicFace(paint, feeds: log.feeds, actions: log));
      await tester.tap(find.text('Spotify'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Edge'));
      await tester.pumpAndSettle();
      expect(log.asked, [('use', 'MSEdge')]);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('semua ukuran dan bentuk muat', (tester) async {
      final log = _Log()
        ..feeds.take({
          'music': _song({
            'title': 'Judul lagu yang panjang sekali sampai tidak muat di satu baris (Remastered)',
            'artist': 'Penyanyi dengan nama yang juga panjang sekali',
          }),
        });
      for (final style in [null, 'side', 'cover', 'text']) {
        for (final size in const [
          Size(120, 120), Size(252, 120), Size(384, 120), Size(120, 252), //
          Size(252, 252), Size(516, 252), Size(384, 384),
        ]) {
          await _show(tester, (paint) => MusicFace(paint, feeds: log.feeds, actions: log),
              size: size, props: {'style': ?style});
          expect(tester.takeException(), isNull, reason: '$style $size');
        }
      }
      log.feeds.take({'music': <String, dynamic>{}});
      await tester.pump();
      expect(find.text('Tidak ada lagu yang diputar'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('lirik', () {
    final lines = [
      for (var i = 0; i < 40; i++) [i * 5000, 'Baris ke-$i'],
    ];

    Color colorOf(WidgetTester tester, String text) =>
        tester.widget<Text>(find.text(text)).style!.color!;

    testWidgets('baris yang dinyanyikan menyala dan terlihat', (tester) async {
      final log = _Log()
        ..feeds.take({
          'music': _song({'position': 101000}),
          'lyrics': {'lines': lines},
        });
      await _show(tester, (paint) => LyricsFace(paint, feeds: log.feeds, actions: log));
      await tester.pumpAndSettle();
      expect(colorOf(tester, 'Baris ke-20'), Colors.white);
      expect(colorOf(tester, 'Baris ke-19'), isNot(Colors.white));
      final box = tester.getRect(find.byType(LyricsFace));
      expect(box.contains(tester.getCenter(find.text('Baris ke-20'))), isTrue);

      await tester.tap(find.text('Baris ke-21'));
      expect(log.asked, [('seek', 105.0)]);

      log.feeds.take({'music': _song({'position': 0})});
      await tester.pumpAndSettle();
      expect(colorOf(tester, 'Baris ke-0'), Colors.white);
      expect(box.contains(tester.getCenter(find.text('Baris ke-0'))), isTrue);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('keadaan tanpa lirik dijelaskan', (tester) async {
      final log = _Log();
      await _show(tester, (paint) => LyricsFace(paint, feeds: log.feeds, actions: log));
      for (final (data, text) in [
        ({'off': true}, 'Lirik belum dinyalakan'),
        ({'none': true}, 'tidak ditemukan'),
        ({'instrumental': true}, 'tidak bersyair'),
        ({'plain': ['Tanpa waktu', 'Tetap terbaca']}, 'Tetap terbaca'),
        (<String, dynamic>{}, 'Tidak ada lagu'),
      ]) {
        log.feeds.take({'lyrics': data});
        await tester.pump();
        expect(find.textContaining(text), findsOneWidget);
      }
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('pencarian di internet dinyalakan dari PC', (tester) async {
      final port = FakePort()..arrive();
      final draft = DeckDraft(onSave: (_) => true)..load(port.info['deck']);
      draft.add({'kind': 'lyrics'});
      draft.edit((draft.folder['tiles'] as List).last['id']);
      await tester.pumpWidget(MaterialApp(
        theme: appTheme(AppColors.night),
        home: Scaffold(body: LyricsEditor(draft: draft, port: port)),
      ));
      await tester.tap(find.bySemanticsLabel('Cari lirik di internet').last);
      expect(port.sent.last, {'t': 'set_lyrics', 'on': true});
      expect(find.textContaining('lrclib.net'), findsOneWidget);
      await tester.pump(const Duration(seconds: 1));
    });
  });

  group('cuaca', () {
    final weather = Feeds.sample()['weather']!;

    testWidgets('semua ukuran dan bentuk muat', (tester) async {
      for (final style in [null, 'now', 'hours', 'days']) {
        for (final size in const [
          Size(120, 120), Size(252, 120), Size(516, 120), Size(120, 252), //
          Size(252, 252), Size(384, 384),
        ]) {
          await _show(tester, (paint) => WeatherFace(paint, data: weather),
              size: size, props: {'style': ?style});
          expect(tester.takeException(), isNull, reason: '$style $size');
        }
      }
      await _show(tester, (paint) => WeatherFace(paint, data: weather));
      expect(find.text('Jakarta'), findsOneWidget);
      expect(find.text('31°'), findsWidgets);
    });

    testWidgets('kota yang belum dipilih atau gagal dijelaskan', (tester) async {
      for (final (data, text) in [
        (null, 'Mengambil cuaca'),
        (<String, dynamic>{}, 'tentukan kotanya'),
        ({'main': {'id': 'a', 'name': 'Bogor'}, 'places': {'a': {'problem': 'tidak ada internet'}}},
            'tidak ada internet'),
      ]) {
        await _show(tester, (paint) => WeatherFace(paint, data: data));
        expect(find.textContaining(text), findsOneWidget);
      }
    });

    testWidgets('kota dicari, yang pertama jadi kota utama', (tester) async {
      final port = FakePort()
        ..arrive()
        ..answers['find_place'] = [
          {'id': '-6.60,106.80', 'name': 'Bogor', 'region': 'Jawa Barat, Indonesia', 'lat': -6.6, 'lon': 106.8},
        ];
      final draft = DeckDraft(onSave: (_) => true)..load(port.info['deck']);
      draft.add({'kind': 'weather'});
      draft.edit((draft.folder['tiles'] as List).last['id']);
      await tester.pumpWidget(MaterialApp(
        theme: appTheme(AppColors.night),
        home: Scaffold(
          body: SingleChildScrollView(child: WeatherEditor(draft: draft, port: port)),
        ),
      ));

      Future<void> pick() async {
        await tester.tap(find.byWidgetPredicate(
            (w) => w is Text && {'Pilih kota', 'Ganti kota'}.contains(w.data)));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), 'bogor');
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Jawa Barat, Indonesia'));
        await tester.pumpAndSettle();
      }

      const bogor = {'id': '-6.60,106.80', 'name': 'Bogor', 'lat': -6.6, 'lon': 106.8};
      await pick();
      expect(port.sent.where((m) => m['t'] == 'find_place').single['words'], 'bogor');
      expect(port.sent.last, {'t': 'set_place', 'place': bogor});
      expect(draft.tile!['props']['place'], isNull);

      port.info = {...port.info, 'place': {'id': 'x', 'name': 'Jakarta', 'lat': 0, 'lon': 0}};
      await pick();
      expect(draft.tile!['props']['place'], bogor);
      await tester.pump(const Duration(seconds: 1));
    });
  });
}
