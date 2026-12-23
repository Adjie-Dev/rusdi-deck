import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rusdi_deck/editor/catalog.dart';
import 'package:rusdi_deck/editor/draft.dart';
import 'package:rusdi_deck/editor/gauge_editor.dart';
import 'package:rusdi_deck/editor/settings_page.dart';
import 'package:rusdi_deck/editor/steps_editor.dart';
import 'package:rusdi_deck/lucide.dart';
import 'package:rusdi_deck/theme.dart';
import 'package:rusdi_deck/tiles/discord_face.dart';
import 'package:rusdi_deck/tiles/feeds.dart';
import 'package:rusdi_deck/tiles/tile_button.dart';
import 'package:rusdi_deck/tiles/tile_face.dart';

import 'fake_port.dart';

class _Log implements TileActions {
  final asked = <String>[];

  @override
  void discord(String what, [Map<String, dynamic> more = const {}]) =>
      asked.add([what, ...more.values].join(' '));

  @override
  final feeds = Feeds();

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

Map<String, dynamic> _voice([Map<String, dynamic> more = const {}]) => {
      'muted': false,
      'deaf': false,
      'channel': {'id': '10', 'name': 'Ngobrol'},
      'people': [
        {'id': '1', 'name': 'Bagas', 'volume': 100, 'me': true},
        {'id': '2', 'name': 'Rani', 'volume': 120, 'speaking': true},
        {'id': '3', 'name': 'Dimas', 'volume': 100, 'silenced': true},
      ],
      ...more,
    };

Future<_Log> _show(WidgetTester tester, Map<String, dynamic> voice,
    {Size size = const Size(252, 252), Map<String, dynamic> props = const {}}) async {
  final log = _Log()..feeds.take({'discord': voice});
  await tester.pumpWidget(MaterialApp(
    theme: appTheme(AppColors.night),
    home: Scaffold(
      body: Center(
        child: SizedBox.fromSize(
          size: size,
          child: DiscordFace(
            FacePaint(
              props: props,
              vars: const {},
              ink: Colors.white,
              fill: Colors.blue,
              colors: AppColors.night,
              inset: 12,
            ),
            feeds: log.feeds,
            actions: log,
          ),
        ),
      ),
    ),
  ));
  return log;
}

Future<FakePort> _page(WidgetTester tester, Widget Function(FakePort port, DeckDraft draft) body,
    {Map<String, dynamic>? tile, Map<String, dynamic> info = const {}}) async {
  tester.view.physicalSize = const Size(1280, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final port = FakePort()..arrive();
  port.info = {...port.info, ...info};
  final draft = DeckDraft(onSave: (deck) => port.send({'t': 'save_deck', 'deck': deck}))
    ..load(port.info['deck'] as Json);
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
  return port;
}

Future<FakePort> _settings(WidgetTester tester, SettingsPart part,
    {Map<String, dynamic> info = const {}, Map<String, dynamic> answers = const {}}) async {
  final port = await _page(
    tester,
    (port, _) => Builder(
      builder: (context) => TextButton(
        onPressed: () => openSettings(context, port, part),
        child: const Text('buka'),
      ),
    ),
    info: info,
  );
  port.answers.addAll(answers);
  await tester.tap(find.text('buka'));
  await tester.pumpAndSettle();
  return port;
}

void main() {
  setUpAll(loadFonts);

  group('widget', () {
    testWidgets('channel, orang, dan tombolnya', (tester) async {
      final log = await _show(tester, _voice());
      expect(find.text('Ngobrol'), findsOneWidget);
      expect(find.text('120%'), findsOneWidget);
      expect(find.text('Bisu'), findsOneWidget);
      await tester.tap(find.byIcon(Lucide.mic));
      await tester.tap(find.byIcon(Lucide.headphones));
      await tester.tap(find.byIcon(Lucide.phoneOff));
      expect(log.asked, ['mute', 'deafen', 'leave']);
    });

    testWidgets('volume satu orang digeser setelah namanya disentuh', (tester) async {
      final log = await _show(tester, _voice());
      await tester.tap(find.text('Bagas'));
      await tester.pump();
      expect(find.byIcon(Lucide.volumeX), findsNothing);
      await tester.tap(find.text('Dimas'));
      await tester.pump();
      await tester.tap(find.byIcon(Lucide.volumeX));
      expect(log.asked, ['silence 3']);

      await tester.tap(find.text('Rani'));
      await tester.pump();
      final bar = find.byType(FractionallySizedBox);
      final line = tester.getRect(find.ancestor(of: bar, matching: find.byType(GestureDetector)).first);
      final drag = await tester.startGesture(line.centerLeft + const Offset(10, 0));
      await drag.moveBy(const Offset(30, 0));
      await tester.pump(const Duration(milliseconds: 80));
      await drag.moveTo(line.center);
      await drag.up();
      await tester.pump();
      expect(log.asked.last, 'volume 2 100.0');
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('mic ikut mati selama tuli, dan tombol keluar hilang di luar channel', (tester) async {
      await _show(tester, _voice({'deaf': true, 'channel': null, 'people': <dynamic>[]}));
      expect(find.text('Tidak di channel'), findsOneWidget);
      expect(find.byIcon(Lucide.micOff), findsOneWidget);
      expect(find.byIcon(Lucide.headphoneOff), findsOneWidget);
      expect(find.byIcon(Lucide.phoneOff), findsNothing);
    });

    testWidgets('masalahnya ditulis di widget', (tester) async {
      await _show(tester, {'problem': 'Discord tidak terbuka'});
      expect(find.text('Discord tidak terbuka'), findsOneWidget);
    });

    for (final size in const [Size(120, 120), Size(252, 120), Size(384, 120), Size(120, 252), Size(252, 384)]) {
      testWidgets('muat di ukuran ${size.width.round()}x${size.height.round()}', (tester) async {
        final crowd = [
          for (var i = 0; i < 14; i++)
            {'id': '$i', 'name': 'Orang dengan nama panjang $i', 'volume': 90, 'speaking': i.isEven},
        ];
        final log = await _show(tester, _voice({'people': crowd}), size: size);
        if (size == const Size(120, 120)) {
          await tester.tap(find.byType(DiscordFace));
          expect(log.asked, ['mute']);
        }
      });
    }
  });

  group('editor', () {
    testWidgets('memilih game Steam mengisi tujuan, nama, dan sampulnya', (tester) async {
      late DeckDraft draft;
      final port = await _page(tester, (port, d) {
        draft = d;
        return StepsEditor(
          steps: d.steps('tap'),
          port: port,
          draft: d,
          onChanged: (next, {merge}) => d.setSteps('tap', next, merge: merge),
        );
      }, tile: presets['Tombol']![1].tile);
      port.answers['list_apps'] = [
        {'name': 'Assassin\'s Creed Valhalla', 'path': 'steam://rungameid/2208920', 'from': 'Steam', 'art': 'e:/a.jpg'},
      ];
      port.answers['add_assets'] = [
        {'id': 'sampul-1.jpg', 'kind': 'image', 'name': 'library'},
      ];
      await tester.tap(find.text('Pilih aplikasi'));
      await tester.pumpAndSettle();
      expect(find.text('Steam'), findsOneWidget);
      await tester.tap(find.text('Assassin\'s Creed Valhalla'));
      await tester.pumpAndSettle();
      final Json props = draft.tile!['props'];
      expect(draft.steps('tap').single['args']['target'], 'steam://rungameid/2208920');
      expect((props['label'], props['image'], props['icon']),
          ('Assassin\'s Creed Valhalla', 'sampul-1.jpg', null));
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('voice channel dipilih dari daftar servernya', (tester) async {
      late DeckDraft draft;
      final port = await _page(tester, (port, d) {
        draft = d;
        return StepsEditor(
          steps: d.steps('tap'),
          port: port,
          draft: d,
          onChanged: (next, {merge}) => d.setSteps('tap', next, merge: merge),
        );
      }, tile: {
        'props': {'label': 'Mabar'},
        'triggers': {
          'tap': [newStep('discord_join')]
        },
      });
      port.answers['discord_channels'] = [
        {'id': '10', 'name': 'Ngobrol', 'server': 'Mabar Malam'},
      ];
      await tester.tap(find.text('Pilih channel'));
      await tester.pumpAndSettle();
      expect(find.text('Mabar Malam'), findsOneWidget);
      await tester.tap(find.text('Ngobrol'));
      await tester.pumpAndSettle();
      expect(draft.steps('tap').single['args'], {'channel': '10', 'name': 'Ngobrol'});
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('meter suhu memakai derajat, bukan persen', (tester) async {
      late DeckDraft draft;
      await _page(tester, (port, d) {
        draft = d;
        return GaugeEditor(draft: d, port: port);
      }, tile: {
        'kind': 'gauge',
        'props': {
          'gauges': [
            {'var': 'cpu', 'label': 'CPU', 'icon': 'cpu'},
          ],
        },
      });
      await tester.tap(find.text('Pemakaian CPU (%)'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Suhu GPU (°C)').last);
      await tester.pumpAndSettle();
      final Json gauge = (draft.tile!['props']['gauges'] as List).single;
      expect((gauge['var'], gauge['unit'], gauge['label']), ('gpu_suhu', '°C', 'GPU'));
      await tester.pump(const Duration(seconds: 1));
    });
  });

  group('pengaturan', () {
    testWidgets('login Discord mengirim kunci yang ditempel, dan menampilkan masalahnya', (tester) async {
      final port = await _settings(tester, SettingsPart.discord,
          answers: {'discord_login': 'Client Secret tidak cocok dengan Client ID.'});
      final send = find.widgetWithText(FilledButton, 'Sambungkan');
      expect(tester.widget<FilledButton>(send).onPressed, isNull);
      await tester.enterText(find.byType(TextField).first, ' 123456 ');
      await tester.enterText(find.byType(TextField).last, 'rahasia');
      await tester.pump();
      expect(tester.widget<TextField>(find.byType(TextField).last).obscureText, isTrue);
      await tester.tap(send);
      await tester.pumpAndSettle();
      expect(port.sent.last, {'t': 'discord_login', 'client': '123456', 'secret': 'rahasia'});
      expect(find.text('Client Secret tidak cocok dengan Client ID.'), findsOneWidget);
    });

    testWidgets('tanpa kabel maya, cara memasangnya yang tampil', (tester) async {
      await _settings(tester, SettingsPart.toMic, answers: {
        'list_cables': {'cables': <dynamic>[], 'mics': <dynamic>[]},
      });
      expect(find.text('Pasang kabel suara maya dulu'), findsOneWidget);
    });

    testWidgets('suara ke mic dinyalakan dengan kabel yang ditemukan', (tester) async {
      final port = await _settings(tester, SettingsPart.toMic, info: {
        'to_mic': {'on': false, 'cable': null, 'mic': null, 'mic_volume': 1.0, 'sound_volume': 0.7},
      }, answers: {
        'list_cables': {
          'cables': [
            {'id': 'k', 'name': 'CABLE Input (VB-Audio Virtual Cable)', 'mic': 'CABLE Output (VB-Audio Virtual Cable)'},
          ],
          'mics': [
            {'id': 'm', 'name': 'Microphone (USB)'},
            {'id': 'o', 'name': 'CABLE Output (VB-Audio Virtual Cable)'},
          ],
        },
      });
      expect(find.text('70%'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('Kirim soundboard ke mic'));
      await tester.pump();
      expect(port.sent.last['t'], 'set_to_mic');
      final Json route = port.sent.last['route'];
      expect((route['on'], route['cable'], route['sound_volume']), (true, 'k', 0.7));
    });
  });
}
