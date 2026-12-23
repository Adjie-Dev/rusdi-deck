import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rusdi_deck/model/deck.dart';
import 'package:rusdi_deck/net/pairing.dart';
import 'package:rusdi_deck/tiles/gauges.dart';
import 'package:rusdi_deck/tiles/icon_catalog.dart';
import 'package:rusdi_deck/tiles/fit_text.dart';
import 'package:rusdi_deck/tiles/template.dart';
import 'package:rusdi_deck/tiles/feeds.dart';
import 'package:rusdi_deck/tiles/tile_button.dart';
import 'package:rusdi_deck/tiles/tile_face.dart';
import 'package:rusdi_deck/tiles/tile_grid.dart';

Tile sound(String label) => Tile.fromJson({
      'id': 'suara:$label.mp3',
      'kind': 'sound',
      'x': 0,
      'y': 0,
      'w': 1,
      'h': 1,
      'props': {'label': label},
      'triggers': ['down'],
    });

class _Log implements TileActions {
  _Log(this.entries);

  final List<String> entries;

  @override
  void press(String tile, String kind) => entries.add('$tile:$kind');

  @override
  void slide(String tile, double value) => entries.add('$tile=$value');

  @override
  void refresh(String kind) => entries.add('segarkan $kind');

  @override
  void mix(String id, {double? set, bool? mute}) => entries.add('$id ${set ?? mute}');

  @override
  void useDevice(String id) => entries.add('pakai $id');

  @override
  void joinEvent(String id) => entries.add('gabung $id');

  @override
  void music(String what, [Object? value]) => entries.add('musik $what');

  @override
  void timer(String tile, String what, [int by = 0]) {}
  @override
  void todo(String list, String what, [Map<String, dynamic> more = const {}]) {}
  @override
  void studio(String what, [Map<String, dynamic> more = const {}]) {}

  @override
  void discord(String what, [Map<String, dynamic> more = const {}]) =>
      entries.add('discord $what ${more.values.join(' ')}'.trim());

  @override
  final feeds = Feeds();
}

Widget grid(List<Tile> tiles, List<String> log) => MaterialApp(
      home: Scaffold(
        body: FlowGrid(
          tiles: tiles,
          playing: const {},
          actions: _Log(log),
        ),
      ),
    );

void main() {
  test('kode pairing sama dengan hitungan di PC', () {
    expect(pairingCode(List.filled(32, 1), 'hp'.codeUnits, 'pc'.codeUnits), '790247');
  });

  test('hex bolak-balik', () {
    expect(toHex(fromHex('000fff')), '000fff');
  });

  testWidgets('suara menyala saat jari menyentuh, bukan saat dilepas', (tester) async {
    final log = <String>[];
    await tester.pumpWidget(grid([sound('HALAH NYOCOT'), sound('Wadidaw')], log));
    final finger = await tester.startGesture(tester.getCenter(find.text('HALAH NYOCOT')));
    expect(log, ['suara:HALAH NYOCOT.mp3:down']);
    await finger.up();
    await tester.pumpAndSettle();
    expect(log, ['suara:HALAH NYOCOT.mp3:down']);
  });

  testWidgets('menggulir daftar panjang tidak membunyikan suara', (tester) async {
    final log = <String>[];
    final many = [for (var i = 1; i <= 80; i++) sound('Suara $i')];
    await tester.pumpWidget(grid(many, log));
    await tester.drag(find.text('Suara 1'), const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(log, isEmpty);

    final visible = find.textContaining('Suara').hitTestable().first;
    await tester.tap(visible);
    await tester.pumpAndSettle();
    expect(log, hasLength(1));
  });

  testWidgets('ketuk, tahan, dan ketuk dua kali dibedakan', (tester) async {
    final log = <String>[];
    final tile = Tile.fromJson({
      'id': 'obs',
      'kind': 'button',
      'x': 0,
      'y': 0,
      'w': 1,
      'h': 1,
      'props': {'label': 'OBS'},
      'triggers': ['tap', 'hold', 'double'],
    });
    await tester.pumpWidget(MaterialApp(home: TileButton(tile: tile, cell: 120, actions: _Log(log))));
    final center = tester.getCenter(find.text('OBS'));

    await tester.tapAt(center);
    await tester.pump(const Duration(milliseconds: 300));
    expect(log, ['obs:tap']);

    log.clear();
    await tester.tapAt(center);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tapAt(center);
    await tester.pump(const Duration(milliseconds: 300));
    expect(log, ['obs:double']);

    log.clear();
    final finger = await tester.startGesture(center);
    await tester.pump(const Duration(milliseconds: 500));
    await finger.up();
    await tester.pump(const Duration(milliseconds: 300));
    expect(log, ['obs:hold']);
  });

  testWidgets('slider mengikuti jari', (tester) async {
    final log = <String>[];
    final tile = Tile.fromJson({
      'id': 'vol',
      'kind': 'slider',
      'x': 0,
      'y': 0,
      'w': 3,
      'h': 1,
      'props': {'label': 'Volume', 'var': 'volume'},
      'triggers': <String>[],
    });
    await tester.pumpWidget(MaterialApp(
      home: Center(
        child: SizedBox(
          width: 400,
          height: 100,
          child: TileButton(
            tile: tile,
            cell: 100,
            actions: _Log(log),
            vars: const {'volume': 10},
          ),
        ),
      ),
    ));
    expect(find.text('10'), findsOneWidget);
    await tester.tapAt(tester.getTopLeft(find.byType(TileButton)) + const Offset(300, 50));
    await tester.pump(const Duration(milliseconds: 60));
    expect(log.last, 'vol=75.0');
    expect(find.text('75'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('10'), findsOneWidget);
  });

  test('teks dengan nilai dari PC', () {
    expect(fillTemplate('CPU {{ cpu }}% {{ram}}', {'cpu': 42}), 'CPU 42% –');
    expect(holds(91, 'above', '90'), isTrue);
    expect(holds(true, 'equal', 'true'), isTrue);
    expect(holds(null, 'different', 1), isFalse);
  });

  test('tombol sebesar mungkin selama masih muat', () {
    expect(FlowGrid.arrange(1, const Size(800, 360), 0.1).scrolls, isFalse);
    expect(FlowGrid.arrange(8, const Size(800, 360), 0.1).scrolls, isFalse);
    expect(FlowGrid.arrange(80, const Size(800, 360), 0.1).scrolls, isTrue);
  });

  test('ukuran teks menyesuaikan kotak', () {
    const style = TextStyle(fontWeight: FontWeight.w800);
    final big = FitText.sizeFor('HALAH NYOCOT', style, const Size(300, 200), 40, 11);
    final small = FitText.sizeFor('HALAH NYOCOT', style, const Size(90, 70), 40, 11);
    expect(big, greaterThan(small));
    expect(small, greaterThanOrEqualTo(11));
  });

  test('meter dibagi seperti acuan', () {
    final tall = gaugeLayout(6, 228 / 372);
    expect((tall.cols, tall.rows), (2, 3));
    expect(tall.scale, closeTo(0.5, 0.05));
    final small = gaugeLayout(2, 1);
    expect((small.cols, small.rows, small.scale), (2, 1, 0.5));
    expect(gaugeLayout(3, 0.27).cols, 1);
  });

  test('keadaan pertama yang cocok menang, susunan lama tetap terbaca', () {
    final props = {
      'color': '#111111',
      'states': [
        {'var': 'cpu', 'is': 'above', 'value': 90, 'color': '#FF0000'},
        {'var': 'cpu', 'is': 'above', 'value': 50, 'color': '#FFFF00'},
      ],
    };
    expect(shownProps(props, {'cpu': 95})['color'], '#FF0000');
    expect(shownProps(props, {'cpu': 60})['color'], '#FFFF00');
    expect(shownProps(props, {'cpu': 10})['color'], '#111111');
    final old = {
      'label': 'Suara',
      'when': {'var': 'bisu', 'is': 'equal', 'value': 'true', 'label': 'Bisu'},
    };
    expect(shownProps(old, {'bisu': true})['label'], 'Bisu');
    expect(shownProps(old, {'bisu': false})['label'], 'Suara');
  });

  test('semua ikon umum ada gambarnya', () {
    expect([for (final name in commonIcons.keys) if (iconNamed(name) == null) name], isEmpty);
    expect(findIcons('musik'), contains('music'));
  });
}
