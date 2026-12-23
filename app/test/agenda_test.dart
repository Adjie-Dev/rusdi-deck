import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rusdi_deck/theme.dart';
import 'package:rusdi_deck/tiles/agenda_face.dart';
import 'package:rusdi_deck/tiles/feeds.dart';
import 'package:rusdi_deck/tiles/tile_button.dart';
import 'package:rusdi_deck/tiles/tile_face.dart';

class _Log implements TileActions {
  final joined = <String>[];

  @override
  void joinEvent(String id) => joined.add(id);

  @override
  final feeds = Feeds();

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

int _clock(int day, int hour, [int minute = 0]) =>
    DateTime(2026, 12, day, hour, minute).millisecondsSinceEpoch ~/ 1000;

final _agenda = {
  'agenda': {
    'calendars': [
      {'id': 'kerja', 'name': 'Kerja', 'color': '#4285F4'},
      {'id': 'libur', 'name': 'Libur', 'color': '#0B8043'},
    ],
    'events': [
      {'id': 'a', 'calendar': 'kerja', 'title': 'Standup', 'start': _clock(23, 8), 'end': _clock(23, 8, 15)},
      {
        'id': 'b', 'calendar': 'kerja', 'title': 'Rapat mingguan', 'start': _clock(23, 10), //
        'end': _clock(23, 11), 'join': true, 'place': 'Ruang Melati', 'note': 'Bawa laporan',
      },
      {
        'id': 'c', 'calendar': 'libur', 'title': 'Cuti bersama', 'day': '2026-12-24', 'last': '2026-12-26', //
        'start': 0, 'end': 0,
      },
    ],
  },
};

Future<_Log> _show(WidgetTester tester, Map<String, dynamic> props, {Size size = const Size(260, 260)}) async {
  final log = _Log();
  log.feeds.take(_agenda);
  await tester.pumpWidget(MaterialApp(
    theme: appTheme(AppColors.night),
    home: Scaffold(
      body: Center(
        child: SizedBox.fromSize(
          size: size,
          child: Builder(
            builder: (context) => AgendaFace(
              FacePaint(
                props: props,
                vars: const {},
                ink: Colors.white,
                fill: Colors.blue,
                colors: context.colors,
                inset: 10,
              ),
              feeds: log.feeds,
              actions: log,
              now: DateTime(2026, 12, 23, 9, 35),
            ),
          ),
        ),
      ),
    ),
  ));
  return log;
}

void main() {
  testWidgets('daftar melewati acara yang sudah selesai dan menulis acara beberapa hari sekali', (tester) async {
    await _show(tester, {});
    expect(find.text('Standup'), findsNothing);
    expect(find.text('Hari ini'), findsOneWidget);
    expect(find.text('10.00'), findsOneWidget);
    expect(find.text('Besok'), findsOneWidget);
    expect(find.text('Cuti bersama'), findsOneWidget);
  });

  testWidgets('rincian acara membuka meeting di PC', (tester) async {
    final log = await _show(tester, {});
    await tester.tap(find.text('Rapat mingguan'));
    await tester.pumpAndSettle();
    expect(find.text('Ruang Melati'), findsOneWidget);
    expect(find.text('Bawa laporan'), findsOneWidget);
    await tester.tap(find.text('Gabung di PC'));
    await tester.pumpAndSettle();
    expect(log.joined, ['b']);
    expect(find.text('Ruang Melati'), findsNothing);
  });

  testWidgets('hitung mundur ke acara berikutnya di ukuran kecil', (tester) async {
    await _show(tester, {'style': 'next'}, size: const Size(150, 72));
    expect(find.text('25 mnt lagi'), findsOneWidget);
    expect(find.text('10.00 sampai 11.00'), findsOneWidget);
  });

  testWidgets('sebulan menandai hari dan membuka isinya', (tester) async {
    await _show(tester, {'style': 'month'});
    expect(find.text('Desember 2026'), findsOneWidget);
    await tester.tap(find.text('25'));
    await tester.pumpAndSettle();
    expect(find.text('Cuti bersama'), findsOneWidget);
    await tester.tap(find.text('Tutup'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('26'));
    await tester.pumpAndSettle();
    expect(find.text('Cuti bersama'), findsNothing);
  });

  testWidgets('kalender yang disembunyikan tidak tampil', (tester) async {
    await _show(tester, {
      'hide': ['libur'],
    });
    expect(find.text('Cuti bersama'), findsNothing);
    expect(find.text('Rapat mingguan'), findsOneWidget);
  });

  test('sisa waktu', () {
    Event at(int day, int hour, int minute) => Event({
          'id': 'x', 'calendar': 'k', 'title': 't', //
          'start': _clock(day, hour, minute), 'end': _clock(day, hour, minute) + 600,
        });
    final now = DateTime(2026, 12, 23, 9);
    expect(countdown(at(23, 8, 55), now), 'sedang berlangsung');
    expect(countdown(at(23, 11, 5), now), '2 jam 5 mnt lagi');
    expect(countdown(at(26, 9, 0), now), '3 hari lagi');
  });
}
