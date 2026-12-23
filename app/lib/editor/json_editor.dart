import 'dart:convert';

import 'package:flutter/material.dart';

import '../theme.dart';
import 'catalog.dart';
import 'draft.dart';

/// Isi widget sebagai teks. Tersimpan begitu bentuknya benar.
class JsonEditor extends StatefulWidget {
  const JsonEditor({super.key, required this.draft});

  final DeckDraft draft;

  @override
  State<JsonEditor> createState() => _JsonEditorState();
}

class _JsonEditorState extends State<JsonEditor> {
  static const _pretty = JsonEncoder.withIndent('  ');

  late final _text = TextEditingController(text: _source());
  String? _problem;

  String _source() {
    final tile = widget.draft.tile!;
    return _pretty.convert({
      for (final key in const ['kind', 'props', 'triggers']) key: tile[key],
    });
  }

  @override
  void didUpdateWidget(JsonEditor old) {
    super.didUpdateWidget(old);
    // Diurungkan dari luar: tampilkan isi yang sekarang.
    if (_problem != null) return;
    final now = _source();
    if (jsonEncode(jsonDecode(_text.text)) != jsonEncode(jsonDecode(now))) _text.text = now;
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _changed(String text) {
    final (tile, problem) = _parsed(text);
    setState(() => _problem = problem);
    if (tile != null) widget.draft.replaceTile(tile);
  }

  /// Diperiksa penuh sebelum disimpan, karena isi yang salah bentuk ditolak PC.
  static (Json?, String?) _parsed(String text) {
    final Object? value;
    try {
      value = jsonDecode(text);
    } on FormatException catch (e) {
      final before = text.substring(0, (e.offset ?? 0).clamp(0, text.length));
      return (null, 'Belum benar di baris ${'\n'.allMatches(before).length + 1}.');
    }
    if (value is! Json) return (null, 'Isinya harus diapit { }.');
    final Object? kind = value['kind'], props = value['props'], triggers = value['triggers'];
    if (!kindNames.containsKey(kind)) {
      return (null, 'kind harus salah satu dari ${kindNames.keys.join(', ')}.');
    }
    if (props is! Json) return (null, 'props harus diapit { }.');
    if (triggers is! Json) return (null, 'triggers harus diapit { }.');
    for (final MapEntry(:key, value: steps) in triggers.entries) {
      if (!triggerNames.containsKey(key)) {
        return (null, 'Pemicu $key tidak dikenal. Yang ada: ${triggerNames.keys.join(', ')}.');
      }
      if (steps is! List || !steps.every(_isStep)) {
        return (null, 'Isi $key harus daftar aksi yang dikenal.');
      }
    }
    return ({'kind': kind, 'props': props, 'triggers': triggers}, null);
  }

  static bool _isStep(Object? step) =>
      step is Json &&
      actionCatalog.containsKey(step['action']) &&
      (step['args'] == null || step['args'] is Json) &&
      (step['off'] == null || step['off'] is bool) &&
      (step['note'] == null || step['note'] is String);

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: TextField(
            controller: _text,
            onChanged: _changed,
            expands: true,
            maxLines: null,
            textAlignVertical: TextAlignVertical.top,
            style: const TextStyle(fontFamily: monoFont, height: 1.5),
            decoration: const InputDecoration(contentPadding: EdgeInsets.all(13)),
          ),
        ),
        const SizedBox(height: 10),
        Text(
          _problem == null ? 'Tersimpan begitu isinya benar.' : '$_problem Belum disimpan.',
          style: TextStyle(
              fontSize: TextSize.small, color: _problem == null ? c.faint : c.danger),
        ),
      ],
    );
  }
}
