import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'editor/editor_page.dart';
import 'editor/host_port.dart';
import 'editor/local_link.dart';
import 'theme.dart';

/// Jendela editor di PC. Dibuka oleh Rusdi Deck, yang juga memberi kuncinya.
void main() => runApp(EditorApp(port: LocalLink(Platform.environment['RUSDI_KEY'] ?? '')));

class EditorApp extends StatefulWidget {
  const EditorApp({super.key, required this.port});

  final HostPort port;

  @override
  State<EditorApp> createState() => _EditorAppState();
}

class _EditorAppState extends State<EditorApp> {
  static const _window = MethodChannel('rusdi/window');
  bool? _dark;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: widget.port,
        builder: (context, _) {
          final colors = colorsFor(widget.port.look, MediaQuery.platformBrightnessOf(context));
          if (colors.dark != _dark) {
            _dark = colors.dark;
            unawaited(_window.invokeMethod('dark', colors.dark));
          }
          return MaterialApp(
            title: 'Rusdi Deck',
            theme: appTheme(colors),
            themeAnimationDuration: Duration.zero,
            debugShowCheckedModeBanner: false,
            home: EditorPage(port: widget.port),
          );
        },
      );
}
