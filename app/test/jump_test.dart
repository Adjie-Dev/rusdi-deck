import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rusdi_deck/deck_screen.dart';
import 'package:rusdi_deck/model/deck.dart';
import 'package:rusdi_deck/net/host_link.dart';
import 'package:rusdi_deck/theme.dart';

Map<String, dynamic> _folder(String id, String label) => {
      'id': id,
      'name': id,
      'tiles': [
        {
          'id': 't$id', 'kind': 'button', 'x': 0, 'y': 0, 'w': 1, 'h': 1, //
          'props': {'label': label}, 'triggers': <String>[],
        },
      ],
    };

void main() {
  testWidgets('profil berpindah menurut aplikasi lalu kembali ke folder semula', (tester) async {
    tester.view.physicalSize = const Size(2400, 1080);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
    final link = HostLink()
      ..deck = Deck.fromJson({
        'profiles': [
          {'id': 'a', 'name': 'Utama', 'cols': 5, 'rows': 3, 'folders': [_folder('a1', 'Awal'), _folder('a2', 'Kerja')]},
          {'id': 'b', 'name': 'Game', 'cols': 5, 'rows': 3, 'folders': [_folder('b1', 'Peta')]},
          {'id': 'c', 'name': 'Rekam', 'cols': 5, 'rows': 3, 'folders': [_folder('c1', 'Scene')]},
        ],
      })
      ..state = LinkState.connected;
    await tester.pumpWidget(MaterialApp(
      theme: appTheme(AppColors.night),
      home: DeckScreen(link: link),
    ));
    Future<void> go(Map<String, dynamic> message) async {
      link.jumps.add(Jump.of({...message, 'auto': true}));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }

    await go({'folder': 'a2'});
    expect(find.text('Kerja'), findsOneWidget);
    await go({'profile': 'b'});
    expect(find.text('Peta'), findsOneWidget);
    await go({'profile': 'c'});
    expect(find.text('Scene'), findsOneWidget);
    await go({'back': true});
    expect(find.text('Kerja'), findsOneWidget);

    // Setelah pindah lagi dengan tangan, tidak ditarik kembali.
    await go({'profile': 'b'});
    await go({'folder': 'c1'});
    await go({'back': true});
    expect(find.text('Scene'), findsOneWidget);
  });
}
