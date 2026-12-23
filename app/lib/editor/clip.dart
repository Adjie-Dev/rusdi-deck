import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'draft.dart';
import 'fields.dart';

Future<void> copyChosen(DeckDraft draft, {bool cut = false}) async {
  final text = draft.copy();
  if (text == null) return;
  await Clipboard.setData(ClipboardData(text: text));
  if (cut) draft.removeChosen();
}

Future<List<Json>?> _clip(BuildContext context) async {
  final clip = DeckDraft.clipOf((await Clipboard.getData(Clipboard.kTextPlain))?.text);
  if (clip == null && context.mounted) say(context, 'Belum ada widget yang disalin.');
  return clip;
}

Future<void> pasteClip(BuildContext context, DeckDraft draft) async {
  final clip = await _clip(context);
  if (clip == null) return;
  final lost = draft.paste(clip);
  if (lost > 0 && context.mounted) {
    say(context, 'Folder ini penuh. $lost widget tidak kebagian tempat.');
  }
}

/// Rupa widget yang disalin dipakai semua widget yang dipilih.
Future<void> pasteStyle(BuildContext context, DeckDraft draft) async {
  final clip = await _clip(context);
  if (clip != null) draft.pasteStyle(clip);
}

void duplicateChosen(BuildContext context, DeckDraft draft) {
  if (draft.chosen.isEmpty) return;
  draft.cell = null;
  if (draft.paste(draft.chosenTiles) > 0) say(context, 'Folder ini penuh.');
}
