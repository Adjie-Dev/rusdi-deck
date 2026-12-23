import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rusdi_deck/editor/catalog.dart';
import 'package:rusdi_deck/editor/draft.dart';
import 'package:rusdi_deck/editor/live_editors.dart';
import 'package:rusdi_deck/editor/settings_page.dart';
import 'package:rusdi_deck/editor/steps_editor.dart';
import 'package:rusdi_deck/lucide.dart';
import 'package:rusdi_deck/theme.dart';
import 'package:rusdi_deck/tiles/chat_face.dart';
import 'package:rusdi_deck/tiles/feeds.dart';
import 'package:rusdi_deck/tiles/studio_face.dart';
import 'package:rusdi_deck/tiles/tile_button.dart';
import 'package:rusdi_deck/tiles/tile_face.dart';

import 'fake_port.dart';

class _Log implements TileActions {
  final asked = <String>[];

  @override
  void studio(String what, [Map<String, dynamic> more = const {}]) =>
      asked.add([what, ...more.values].join(' '));

  @override
  final feeds = Feeds();

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

Map<String, dynamic> _obs([Map<String, dynamic> more = const {}]) => {
      'app': 'OBS',
      'scene': 'Main',
      'scenes': ['Main', 'Istirahat'],
      'items': [
        {'name': 'Webcam', 'on': true},
        {'name': 'Alert', 'on': false},
      ],
      'sounds': [
        {'name': 'Mic', 'volume': 50, 'muted': false},
      ],
      'rec': false,
      'live': false,
      'replay': null,
      ...more,
    };

FacePaint _paint(Map<String, dynamic> props) => FacePaint(
      props: props,
      vars: const {},
      ink: Colors.white,
      fill: Colors.blue,
      colors: AppColors.night,
      inset: 12,
    );

Future<_Log> _show(WidgetTester tester, Map<String, dynamic> feeds,
    {Size size = const Size(252, 252), Map<String, dynamic> props = const {}}) async {
  final log = _Log()..feeds.take(feeds);
  await tester.pumpWidget(MaterialApp(
    theme: appTheme(AppColors.night),
    home: Scaffold(
      body: Center(
        child: SizedBox.fromSize(
          size: size,
          child: feeds.containsKey('chat')
              ? ChatFace(_paint(props), feeds: log.feeds)
              : StudioFace(_paint(props), feeds: log.feeds, actions: log),
        ),
      ),
    ),
  ));
  return log;
}

Future<FakePort> _page(WidgetTester tester, Widget Function(FakePort port, DeckDraft draft) body,
    {Map<String, dynamic>? tile, Map<String, dynamic> info = const {}}) async {
  tester.view.physicalSize = const Size(1280, 1600);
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

void main() {
  testWidgets('scene, rekam, dan live yang harus ditahan', (tester) async {
    final log = await _show(tester, {'studio': _obs()});
    await tester.tap(find.text('Istirahat'));
    await tester.tap(find.bySemanticsLabel('Mulai merekam'));
    expect(log.asked, ['scene Istirahat', 'record']);

    // Disentuh sebentar hanya memberi tahu caranya.
    await tester.tap(find.byIcon(Lucide.radio));
    await tester.pump();
    expect(find.text('Tahan untuk live'), findsOneWidget);
    expect(log.asked, hasLength(2));
    await tester.longPress(find.byIcon(Lucide.radio));
    expect(log.asked.last, 'live true');
    await tester.pump(const Duration(seconds: 3));
    expect(find.text('Tahan untuk live'), findsNothing);
  });

  testWidgets('lama rekaman berjalan sendiri dan berhenti saat dijeda', (tester) async {
    final log = await _show(tester, const {});
    log.feeds.take({'studio': _obs({'rec': true, 'rec_since': log.feeds.now - 65000})});
    await tester.pump();
    expect(find.text('1:05'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Jeda rekaman'));
    expect(log.asked, ['pause']);
    log.feeds.take({'studio': _obs({'rec': true, 'paused': true, 'rec_time': 3725000})});
    await tester.pump();
    expect(find.text('1:02:05'), findsOneWidget);
    expect(find.bySemanticsLabel('Lanjutkan rekaman'), findsOneWidget);
    log.feeds.take({'studio': _obs()});
    await tester.pump();
  });

  testWidgets('sumber dan suara', (tester) async {
    var log = await _show(tester, {'studio': _obs()}, props: {'style': 'items'});
    await tester.tap(find.text('Alert'));
    expect(log.asked, ['item Alert Main true']);

    log = await _show(tester, {'studio': _obs()}, props: {'style': 'sounds'});
    await tester.pump();
    await tester.tap(find.bySemanticsLabel('Bisukan Mic'));
    expect(log.asked, ['mute Mic true']);
    await tester.tapAt(tester.getRect(find.byType(FractionallySizedBox)).centerLeft);
    await tester.pump(const Duration(seconds: 1));
    expect(log.asked.last, 'volume Mic 0.0');
  });

  testWidgets('satu kotak jadi tombol rekam', (tester) async {
    final log = await _show(tester, {'studio': _obs()}, size: const Size(120, 120));
    await tester.tap(find.text('Rekam'));
    expect(log.asked, ['record']);
  });

  testWidgets('OBS yang tertutup dijelaskan', (tester) async {
    await _show(tester, {
      'studio': {'problem': 'OBS atau Streamlabs tidak terbuka'}
    });
    expect(find.text('OBS atau Streamlabs tidak terbuka'), findsOneWidget);
  });

  testWidgets('chat beberapa platform jadi satu', (tester) async {
    final chat = {
      'channels': {
        'twitch': {'live': true, 'viewers': 1200, 'title': 'Main santai'},
        'kick': {'live': true, 'viewers': 34},
      },
      'messages': [
        {'from': 'twitch', 'kind': 'chat', 'name': 'Rani', 'text': 'halo bang', 'color': '#000000'},
        {'from': 'kick', 'kind': 'money', 'name': 'Bagas', 'text': 'kopi', 'amount': r'$5'},
        {'from': 'twitch', 'kind': 'member', 'name': 'Tono', 'text': 'Tono subscribed'},
      ],
    };
    await _show(tester, {'chat': chat});
    expect(find.text('1234'), findsOneWidget);
    expect(find.textContaining('halo bang', findRichText: true), findsOneWidget);
    // Namanya sudah ada di pemberitahuannya, jadi tidak ditulis dua kali.
    expect(find.textContaining('Tono Tono', findRichText: true), findsNothing);
    expect(tester.getTopLeft(find.textContaining('halo bang', findRichText: true)).dy,
        lessThan(tester.getTopLeft(find.textContaining('subscribed', findRichText: true)).dy));

    await _show(tester, {'chat': chat}, props: {
      'hide': ['kick']
    });
    await tester.pump();
    expect(find.text('1200'), findsOneWidget);
    expect(find.textContaining('kopi', findRichText: true), findsNothing);

    await _show(tester, {'chat': chat}, size: const Size(252, 120), props: {'style': 'viewers'});
    await tester.pump();
    expect(find.text('penonton'), findsOneWidget);
    expect(find.text('34'), findsOneWidget);
    await _show(tester, {
      'chat': {'empty': true}
    });
    await tester.pump();
    expect(find.textContaining('Belum ada channel'), findsOneWidget);
  });

  testWidgets('nama scene dipilih dari OBS', (tester) async {
    final step = newStep('obs_scene');
    var steps = [step];
    final port = await _page(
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
    if (find.text('Pilih').evaluate().isEmpty) {
      await tester.tap(find.text('Ganti scene').first);
      await tester.pumpAndSettle();
    }
    port.answers['studio_list'] = ['Pembuka', 'Main'];
    await tester.tap(find.text('Pilih'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pembuka'));
    await tester.pumpAndSettle();
    expect(steps.single['args']['name'], 'Pembuka');
    expect(port.sent.last, containsPair('what', 'scenes'));
  });

  testWidgets('channel Twitch disimpan dan platform bisa diputus', (tester) async {
    final port = await _page(
      tester,
      (port, draft) => Builder(
        builder: (context) =>
            TextButton(onPressed: () => openSettings(context, port, SettingsPart.live), child: const Text('buka')),
      ),
      info: {
        'live': {
          'twitch': {'channel': '', 'login': false},
          'youtube': false,
          'kick': {'channel': 'warung'},
          'rumble': false,
        }
      },
    );
    await tester.tap(find.text('buka'));
    await tester.pumpAndSettle();
    port.answers['live_set'] = 'Nama channel Twitch hanya huruf, angka, dan garis bawah.';
    await tester.enterText(find.byType(TextField).first, 'warung kopi');
    await tester.pump();
    await tester.tap(find.text('Simpan'));
    await tester.pumpAndSettle();
    expect(find.textContaining('garis bawah'), findsOneWidget);
    expect(port.sent.last['fields'], {'channel': 'warung kopi'});

    expect(find.text('Kick: warung'), findsOneWidget);
    await tester.ensureVisible(find.text('Putuskan'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Putuskan'));
    expect(port.sent.last, {'t': 'live_logout', 'from': 'kick'});
  });

  testWidgets('platform bisa disembunyikan dari satu widget', (tester) async {
    late DeckDraft draft;
    await _page(
      tester,
      (port, d) {
        draft = d;
        return ChatEditor(draft: d, port: port);
      },
      tile: {'kind': 'chat'},
      info: {
        'live': {
          'twitch': {'channel': 'warung', 'login': false},
          'youtube': true,
        }
      },
    );
    await tester.tap(find.bySemanticsLabel('Tampilkan YouTube'));
    await tester.pump();
    expect(draft.tile!['props']['hide'], ['youtube']);
    await tester.pump(const Duration(seconds: 2));
  });

  test('semua aksi OBS dan Twitch punya isian yang lengkap', () {
    for (final MapEntry(:key, :value) in actionCatalog.entries) {
      for (final arg in value.args) {
        expect(arg.type != ArgType.studio || arg.list != null, isTrue, reason: '$key ${arg.key}');
        if (arg.of case final of?) expect(value.args.map((a) => a.key), contains(of), reason: key);
      }
    }
  });
}
