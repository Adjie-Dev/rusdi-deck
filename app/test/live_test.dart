import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rusdi_deck/model/deck.dart';
import 'package:rusdi_deck/net/screen_link.dart';
import 'package:rusdi_deck/sound_finder.dart';
import 'package:rusdi_deck/theme.dart';
import 'package:rusdi_deck/tiles/feeds.dart';
import 'package:rusdi_deck/tiles/limits_face.dart';
import 'package:rusdi_deck/tiles/mixer_face.dart';
import 'package:rusdi_deck/tiles/tile_button.dart';

class _Link extends ChangeNotifier with ScreenLink {
  final sent = <Map<String, dynamic>>[];
  bool online = true;

  @override
  bool send(Map<String, dynamic> message) {
    if (online) sent.add(message);
    return online;
  }

  Iterable<Map<String, dynamic>> of(String kind) => sent.where((m) => m['t'] == kind);
}

Tile _tile(String kind, int w, int h, [Map<String, dynamic> props = const {}]) => Tile.fromJson(
    {'id': kind, 'kind': kind, 'x': 0, 'y': 0, 'w': w, 'h': h, 'props': props});

Widget _shown(Tile tile, TileActions actions, {double cell = 120}) => MaterialApp(
      theme: appTheme(AppColors.night),
      home: Center(
        child: SizedBox(
          width: tile.w * cell + (tile.w - 1) * 12,
          height: tile.h * cell + (tile.h - 1) * 12,
          child: TileButton(tile: tile, actions: actions, cell: cell),
        ),
      ),
    );

const _board = {
  'outs': [
    {'id': 'out:a', 'name': 'Headphones (MCN-10)', 'volume': 50, 'muted': false, 'main': false},
    {'id': 'out:b', 'name': '1 - LG FULL HD (AMD High Definition Audio Device)', 'volume': 70, 'muted': false, 'main': true},
  ],
  'ins': [
    {'id': 'in:a', 'name': 'Microphone (JETE-W7)', 'volume': 80, 'muted': true, 'main': true},
  ],
  'apps': [
    {'id': 'app:discord', 'name': 'Discord', 'volume': 40, 'muted': false},
  ],
};

void main() {
  test('nama perangkat dipendekkan tanpa kehilangan pembedanya', () {
    expect(shortDevice('Headphones (MCN-10)'), 'MCN-10');
    expect(shortDevice('Speakers (2- Realtek(R) Audio)'), 'Realtek(R) Audio');
    expect(shortDevice('1 - LG FULL HD (AMD High Definition Audio Device)'), 'LG FULL HD');
    expect(shortDevice('VoiceWave Microphone (EaseUS Virtual Device)'), 'VoiceWave Microphone');
  });

  test('yang utama di depan, lalu aplikasi, dan yang disembunyikan hilang', () {
    expect([for (final c in channelsOf(_board)) c.id], ['out:b', 'in:a', 'app:discord', 'out:a']);
    expect([for (final c in channelsOf(_board, hidden: {'in:a'})) c.id],
        ['out:b', 'app:discord', 'out:a']);
    expect(channelsOf(null), isEmpty);
  });

  test('waktu reset menyebut hari kalau masih lama', () {
    final now = DateTime(2026, 12, 23, 1, 50);
    num at(DateTime t) => t.millisecondsSinceEpoch / 1000;
    expect(resetTime(at(DateTime(2026, 12, 23, 3, 30)), now), '03.30');
    expect(resetTime(at(DateTime(2026, 12, 26, 9)), now), 'Sab 09.00');
    expect(resetTime(null, now), '');
  });

  test('PC hanya diberi tahu saat widget yang terlihat berganti', () {
    final link = _Link()
      ..see({'mixer'})
      ..see({'mixer'})
      ..see(const {});
    expect([for (final m in link.of('see')) m['kinds']], [
      ['mixer'],
      [],
    ]);
    link
      ..see({'limits'})
      ..linkClosed()
      ..linkOpened();
    expect(link.of('see').last['kinds'], ['limits']);
  });

  test('pertanyaan yang belum terjawab selesai saat sambungan putus', () async {
    final link = _Link();
    final answer = link.findSounds('nyocot');
    link.linkClosed();
    expect(await answer, isNull);
    link.online = false;
    expect(await link.findSounds('nyocot'), isNull);
  });

  testWidgets('limit menampilkan persen dan diketuk untuk menyegarkan', (tester) async {
    final link = _Link();
    await tester.pumpWidget(_shown(_tile('limits', 2, 2), link));
    expect(find.text('Mengambil angka…'), findsNWidgets(2));
    link.receiveShared({
      't': 'feed',
      'name': 'limits',
      'data': {
        'claude': {
          'at': 1797962539,
          'five': {'used': 31.0, 'resets': 1797967800, 'over': false},
          'week': {'used': 0.0, 'resets': 1797960000, 'over': true},
        },
        'codex': {'problem': 'Login Codex dulu: codex login'},
      },
    });
    await tester.pump();
    expect(find.text('31%'), findsOneWidget);
    expect(find.textContaining('sudah reset'), findsOneWidget);
    expect(find.text('Login Codex dulu: codex login'), findsOneWidget);
    await tester.tap(find.text('31%'));
    expect(link.of('refresh').single['kind'], 'limits');
    expect(tester.takeException(), isNull);
  });

  testWidgets('semua ukuran widget baru muat tanpa meluber', (tester) async {
    final link = _Link()..feeds.take({'mixer': _board});
    for (final kind in liveKinds) {
      for (final (w, h) in const [(1, 1), (2, 1), (1, 2), (2, 2), (4, 2), (3, 1), (2, 4)]) {
        for (final style in const [null, 'ring']) {
          final sample = _Link();
          if (kind == 'limits') sample.feeds.take({'limits': Feeds.sample()['limits']});
          await tester.pumpWidget(_shown(
              _tile(kind, w, h, {'style': ?style}), kind == 'limits' ? sample : link,
              cell: 110));
          expect(tester.takeException(), isNull, reason: '$kind $w x $h $style');
        }
      }
    }
  });

  testWidgets('mixer digeser relatif, dibisukan lewat ikon, dan bisa ganti speaker',
      (tester) async {
    final link = _Link()..feeds.take({'mixer': _board});
    await tester.pumpWidget(_shown(_tile('mixer', 4, 2), link));
    expect(find.text('LG FULL HD'), findsOneWidget);
    expect(find.text('bisu'), findsOneWidget);

    // Sentuhan saja tidak boleh mengubah volume.
    await tester.tap(find.text('40'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(link.of('mix'), isEmpty);

    await tester.drag(find.text('40'), const Offset(0, -60));
    await tester.pump(const Duration(milliseconds: 60));
    final moved = link.of('mix').last;
    expect(moved['id'], 'app:discord');
    expect(moved['set'], greaterThan(55));
    expect(moved['set'], lessThan(95));

    await tester.tap(find.bySemanticsLabel('Bunyikan JETE-W7'));
    expect(link.of('mix').last, {'t': 'mix', 'id': 'in:a', 'mute': false});

    await tester.tap(find.text('LG FULL HD'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Headphones (MCN-10)'));
    await tester.pumpAndSettle(const Duration(seconds: 2));
    expect(link.of('use_device').single['id'], 'out:a');
  });

  testWidgets('cari suara, dengarkan, lalu tambah ke Soundboard', (tester) async {
    final link = _Link();
    final kept = <String>[];
    await tester.pumpWidget(MaterialApp(
      theme: appTheme(AppColors.night),
      home: Scaffold(
        body: SoundFinder(
          link: link,
          playing: (link, () => const {}),
          onKept: (file, _) => kept.add(file),
        ),
      ),
    ));
    expect(link.of('find').single['words'], '');
    await tester.enterText(find.byType(TextField), 'nyocot');
    await tester.pump(const Duration(milliseconds: 200));
    final asked = link.of('find').last;
    expect(asked['words'], 'nyocot');
    link.receiveShared({
      't': 'answer',
      'ask': asked['ask'],
      'value': {
        'noting': false,
        'items': [
          {'id': 'a1', 'name': 'halah nyocot', 'place': 'Music › Soundboard', 'size': 41000, 'kept': false},
        ],
      },
    });
    // Jawaban untuk pencarian lama tidak boleh menimpa yang baru.
    link.receiveShared({
      't': 'answer',
      'ask': link.of('find').first['ask'],
      'value': {'items': const [], 'noting': false},
    });
    await tester.pump();
    await tester.tap(find.text('halah nyocot'));
    expect(link.of('try_found').single['id'], 'a1');
    await tester.tap(find.text('Tambah'));
    link.receiveShared(
        {'t': 'answer', 'ask': link.of('keep_found').single['ask'], 'value': r'D:\a.mp3'});
    await tester.pump();
    expect(kept, [r'D:\a.mp3']);
    expect(find.text('Ditambah'), findsOneWidget);
  });

  testWidgets('hasil pencarian tetap terlihat saat keyboard HP terbuka di posisi tidur', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(873, 393);
    tester.view.viewInsets = const FakeViewPadding(bottom: 262);
    addTearDown(tester.view.reset);
    final link = _Link();
    await tester.pumpWidget(MaterialApp(
      theme: appTheme(AppColors.night),
      home: SoundFinderPage(link: link, playing: () => const {}),
    ));
    link.receiveShared({
      't': 'answer',
      'ask': link.of('find').single['ask'],
      'value': {
        'noting': false,
        'items': [
          {'id': 'a1', 'name': 'halah nyocot', 'place': 'Music › Soundboard', 'size': 41000, 'kept': false},
        ],
      },
    });
    await tester.pump();
    expect(tester.getRect(find.text('halah nyocot')).bottom, lessThan(393 - 262));
    await tester.tap(find.text('halah nyocot'));
    expect(link.of('try_found').single['id'], 'a1');
  });
}
