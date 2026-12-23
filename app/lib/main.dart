import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'connect_screen.dart';
import 'deck_screen.dart';
import 'desk_mode.dart';
import 'net/host_link.dart';
import 'theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  runApp(const RusdiDeck());
}

class RusdiDeck extends StatefulWidget {
  const RusdiDeck({super.key});

  @override
  State<RusdiDeck> createState() => _RusdiDeckState();
}

class _RusdiDeckState extends State<RusdiDeck> {
  final _link = HostLink();
  final _messenger = GlobalKey<ScaffoldMessengerState>();
  late final AppLifecycleListener _lifecycle;
  late final StreamSubscription<String> _notices;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _link.wake, onHide: () => _link.see(const {}));
    _notices = _link.notices.stream.listen(
      (text) => _messenger.currentState?.showSnackBar(SnackBar(content: Text(text))),
    );
    _link.start();
  }

  @override
  void dispose() {
    _notices.cancel();
    _lifecycle.dispose();
    _link.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: _link,
        builder: (context, _) {
          final own = _link.prefs['mode'];
          final look = own == null || own == 'pc' ? _link.look : {..._link.look, 'mode': own};
          return MaterialApp(
            title: 'Rusdi Deck',
            theme: appTheme(colorsFor(look, MediaQuery.platformBrightnessOf(context))),
            debugShowCheckedModeBanner: false,
            scaffoldMessengerKey: _messenger,
            builder: (context, child) => DeskMode(link: _link, child: child!),
            home: switch (_link.state) {
              LinkState.loading => const Scaffold(),
              _ when _link.deck != null => DeckScreen(link: _link),
              LinkState.connecting || LinkState.connected => _Waiting(link: _link),
              _ => ConnectScreen(link: _link),
            },
          );
        },
      );
}

/// Aplikasi baru dibuka dan PC belum menjawab.
class _Waiting extends StatelessWidget {
  const _Waiting({required this.link});

  final HostLink link;

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const CircularProgressIndicator(),
              const SizedBox(height: 20),
              Text('Menyambung ke ${link.host?.name ?? 'PC'}…',
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
              const SizedBox(height: 4),
              Text('Pastikan Rusdi Deck jalan di PC.',
                  style: TextStyle(color: context.colors.muted)),
              const SizedBox(height: 16),
              TextButton(onPressed: link.forget, child: const Text('Ganti PC')),
            ],
          ),
        ),
      );
}
