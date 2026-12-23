import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rusdi_deck/deck_screen.dart';
import 'package:rusdi_deck/desk_mode.dart';
import 'package:rusdi_deck/home_buttons.dart';
import 'package:rusdi_deck/model/deck.dart';
import 'package:rusdi_deck/net/host_link.dart';
import 'package:rusdi_deck/phone_settings.dart';
import 'package:rusdi_deck/theme.dart';

Map<String, dynamic> _tile(String id, String label, {String? sound, Map<String, dynamic>? props}) => {
      'id': id, 'kind': 'button', 'x': 0, 'y': 0, 'w': 1, 'h': 1, 'sound': sound, //
      'props': {'label': label, ...?props}, 'triggers': ['down'],
    };

Map<String, dynamic> _profile(String id, String name, List<Map<String, dynamic>> tiles) => {
      'id': id, 'name': name, 'cols': 2, 'rows': 1, //
      'folders': [
        {'id': 'f$id', 'name': 'Awal', 'tiles': tiles},
        {'id': 'g$id', 'name': 'Kosong', 'tiles': <dynamic>[]},
      ],
    };

class _Phone extends HostLink {
  final sent = <Map<String, dynamic>>[];

  @override
  bool send(Map<String, dynamic> message) {
    sent.add(message);
    return true;
  }
}

/// Yang diminta aplikasi ke Android.
Future<List<MethodCall>> _device(WidgetTester tester) async {
  final calls = <MethodCall>[];
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    const MethodChannel('rusdi/device'),
    (call) async {
      calls.add(call);
      return null;
    },
  );
  return calls;
}

Future<_Phone> _open(WidgetTester tester, {Map<String, dynamic> prefs = const {}}) async {
  tester.view.physicalSize = const Size(2400, 1080);
  tester.view.devicePixelRatio = 2.75;
  addTearDown(tester.view.reset);
  final link = _Phone()
    ..host = SavedHost(id: 'x', name: 'PC', fingerprint: '', token: '', address: '', port: 1)
    ..prefs = prefs
    ..deck = Deck.fromJson({
      'profiles': [
        _profile('a', 'Utama', [_tile('ta', 'Halah')]),
        _profile('b', 'Game', [_tile('tb', 'Peta')]),
      ],
    })
    ..state = LinkState.connected;
  await tester.pumpWidget(MaterialApp(
    theme: appTheme(AppColors.night),
    builder: (context, child) => DeskMode(link: link, child: child!),
    home: DeckScreen(link: link),
  ));
  return link;
}

void main() {
  testWidgets('redup setelah diam, sentuhan pertama hanya membangunkan', (tester) async {
    final calls = await _device(tester);
    final link = await _open(tester, prefs: {'dim': 1});
    await tester.pump(const Duration(seconds: 50));
    await tester.tap(find.text('Halah'));
    expect(link.sent.where((m) => m['t'] == 'press'), hasLength(1));
    await tester.pump(const Duration(seconds: 50));
    expect(find.byType(RestClock), findsNothing, reason: 'sentuhan tadi mengulang hitungannya');
    await tester.pump(const Duration(seconds: 11));
    expect(find.byType(RestClock), findsOneWidget);
    expect(calls.last.arguments, 10);
    expect(link.sent.last, {'t': 'see', 'kinds': ['music']});

    link.feeds.take({
      'music': {'title': 'Kangen', 'artist': 'Dewa 19', 'playing': true}
    });
    await tester.pump();
    expect(find.text('Kangen · Dewa 19'), findsOneWidget);
    final text = tester.renderObject<RenderParagraph>(
        find.descendant(of: find.text('Kangen · Dewa 19'), matching: find.byType(RichText)));
    expect(text.text.style!.decoration, isNot(TextDecoration.underline));

    await tester.tapAt(const Offset(200, 200));
    await tester.pump();
    expect(find.byType(RestClock), findsNothing);
    expect(link.sent.where((m) => m['t'] == 'press'), hasLength(1));
    expect(calls.last.method == 'brightness' && calls.last.arguments == null, isTrue);
    await tester.tap(find.text('Halah'));
    expect(link.sent.where((m) => m['t'] == 'press'), hasLength(2));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('perintah dari PC dan deck yang tetap terlihat', (tester) async {
    final calls = await _device(tester);
    final link = await _open(tester, prefs: {'dim': 0, 'rest': 'deck', 'dimLevel': 3, 'brightness': 70});
    expect(calls.last.arguments, 70);
    await tester.pump(const Duration(hours: 2));
    expect(calls.last.arguments, 70, reason: 'redup sendiri dimatikan');
    link.rests.add(true);
    await tester.pump();
    await tester.pump();
    expect(calls.last.arguments, 3);
    expect(find.text('Halah'), findsOneWidget);
    await tester.tap(find.text('Halah'), warnIfMissed: false);
    await tester.pump();
    expect(link.sent.where((m) => m['t'] == 'press'), isEmpty);
    expect(calls.last.arguments, 70);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('geser dua jari pindah profil, satu jari pindah folder', (tester) async {
    await _device(tester);
    await _open(tester, prefs: {'dim': 0});
    Future<void> swipe(double by) async {
      final all = [
        for (var i = 0; i < 2; i++) await tester.startGesture(Offset(430, 150 + i * 90)),
      ];
      for (var step = 0; step < 6; step++) {
        for (final finger in all) {
          await finger.moveBy(Offset(by / 6, 0));
        }
        await tester.pump(const Duration(milliseconds: 16));
      }
      for (final finger in all) {
        await finger.up();
      }
      await tester.pump(const Duration(milliseconds: 300));
    }

    await swipe(-200);
    expect(find.text('Peta'), findsOneWidget);
    expect(find.text('Game'), findsOneWidget, reason: 'nama profilnya tampil sebentar');
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Game'), findsNothing);
    await swipe(-200);
    expect(find.text('Halah'), findsOneWidget, reason: 'setelah yang terakhir kembali ke awal');
    await tester.pump(const Duration(seconds: 2));
    await tester.flingFrom(const Offset(430, 200), const Offset(-200, 0), 900);
    await tester.pump();
    expect(find.text('Halah'), findsNothing);
    await tester.flingFrom(const Offset(430, 200), const Offset(200, 0), 900);
    await tester.pump();
    expect(find.text('Halah'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('kecerahan sendiri dari pengaturan HP', (tester) async {
    await _device(tester);
    tester.view.physicalSize = const Size(1080, 3600);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
    final link = _Phone();
    await tester.pumpWidget(MaterialApp(theme: appTheme(AppColors.night), home: PhoneSettings(link: link)));
    await tester.tap(find.text('Kecerahan sendiri'));
    await tester.pump();
    expect(link.prefs['brightness'], 60);
    expect(find.byType(Slider), findsOneWidget);
    await tester.tap(find.text('Kecerahan sendiri'));
    await tester.pump();
    expect(link.prefs.containsKey('brightness'), isFalse);
    await tester.tap(find.text('Redup kalau tidak disentuh'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Setelah 10 menit'));
    await tester.pumpAndSettle();
    expect(link.prefs['dim'], 10);
  });

  testWidgets('pembaca layar mendapat nilainya, bukan rumusnya', (tester) async {
    await _device(tester);
    final link = await _open(tester, prefs: {'dim': 0});
    link.vars['halah'] = 3;
    link.deck = Deck.fromJson({
      'profiles': [
        _profile('a', 'Utama', [_tile('ta', 'Halah {{halah}}')]),
      ],
    });
    await tester.pumpWidget(MaterialApp(theme: appTheme(AppColors.night), home: DeckScreen(link: link)));
    expect(find.bySemanticsLabel('Halah 3'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  test('tombol untuk widget di layar utama', () {
    final deck = Deck.fromJson({
      'profiles': [
        _profile('a', 'Utama', [
          _tile('1', 'Halah nyocot', sound: 'suara:halah.mp3', props: {'color': '#FFEB3B'}),
          _tile('2', '{{jam}}'),
          {..._tile('3', 'CPU'), 'kind': 'gauge'},
        ]),
      ],
    });
    final [folder] = homeButtons(deck, AppColors.night);
    expect((folder['id'], folder['name']), ('fa', 'Awal'));
    expect(folder['buttons'], [
      {'tile': '1', 'kind': 'down', 'name': 'Halah nyocot', 'color': '#FFEB3B', 'ink': '#121212', 'sound': true},
      {'tile': '2', 'kind': 'down', 'name': 'Tombol', 'color': '#1A1A1A', 'ink': '#FFFFFF', 'sound': false},
    ]);
  });
}
