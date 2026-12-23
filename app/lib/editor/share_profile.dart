import 'package:flutter/material.dart';

import '../model/deck.dart';
import '../theme.dart';
import 'draft.dart';
import 'fields.dart';
import 'host_port.dart';
import 'tile_editor.dart' show Panel;

Future<void> saveProfileFile(BuildContext context, DeckDraft draft, HostPort port) async {
  final path = await port
      .ask('export', {'name': draft.profile['name'], 'data': draft.exportProfile()});
  if (path is String && context.mounted) say(context, 'Profil tersimpan di $path');
}

/// Tanpa [path] dibuka jendela pilih berkas.
Future<void> openProfileFile(
  BuildContext context,
  DeckDraft draft,
  HostPort port, {
  String? path,
}) async {
  final data = await port.ask('import', {'path': ?path});
  if (data is! Map || !context.mounted) return;
  final Json shared = data.cast();
  try {
    Deck.fromJson({
      'profiles': [shared['profile']]
    });
  } on Object {
    return say(context, 'Isi berkas profil ini tidak lengkap.');
  }
  final runs = runsIn(shared);
  final missing = {
    for (final file in _soundsIn(shared))
      if (!port.sounds.any((s) => s['file'] == file)) file,
  };
  final sure = await openSheet<bool>(
    context,
    (context) => Sheet(
      title: 'Ambil profil ${shared['profile']['name']}?',
      width: 520,
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Batal')),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Ambil profil'),
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            runs.isEmpty
                ? 'Isinya tidak menjalankan apa pun di PC.'
                : 'Tombol di profil ini bisa melakukan hal berikut di PC. '
                    'Ambil hanya kalau pembuatnya dipercaya.',
            style: TextStyle(color: context.colors.muted),
          ),
          if (runs.isNotEmpty) ...[
            const SizedBox(height: 13),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 260),
              child: Panel(
                child: SingleChildScrollView(
                  child: SelectableText(runs.join('\n'),
                      style: const TextStyle(fontFamily: monoFont, fontSize: TextSize.small)),
                ),
              ),
            ),
          ],
          if (missing.isNotEmpty) ...[
            const SizedBox(height: 13),
            Text('${missing.length} suara di profil ini tidak ada di Soundboard PC ini.',
                style: TextStyle(color: context.colors.muted)),
          ],
        ],
      ),
    ),
  );
  if (sure == true) draft.importProfile(shared);
}

Iterable<Json> _stepsIn(Object? value) sync* {
  if (value is List) {
    for (final item in value) {
      yield* _stepsIn(item);
    }
  } else if (value is Map) {
    if (value['action'] is String) yield value.cast();
    for (final item in value.values) {
      yield* _stepsIn(item);
    }
  }
}

Iterable<String> _soundsIn(Json data) => [
      for (final step in _stepsIn(data))
        if (step['action'] == 'sound' && step['args']?['file'] is String) step['args']['file'],
    ];

/// Semua yang bisa dilakukan sebuah profil di PC, supaya terlihat sebelum dipakai.
List<String> runsIn(Json data) => {
      for (final step in _stepsIn(data))
        ?switch ((step['action'], step['args'])) {
          ('command', final Map args) => 'Perintah: ${args['line']}',
          ('open', final Map args) => 'Buka: ${args['target']} ${args['args'] ?? ''}'.trimRight(),
          ('hotkey', final Map args) => 'Tekan: ${args['keys']}',
          ('text', final Map args) => 'Ketik: ${args['text']}',
          ('power', final Map args) => 'Daya PC: ${args['do']}',
          _ => null,
        },
    }.toList();
