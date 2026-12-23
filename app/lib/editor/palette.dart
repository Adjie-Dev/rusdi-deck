import 'package:flutter/material.dart';

import '../theme.dart';
import 'draft.dart';
import 'host_port.dart';

/// Deck yang sedang diubah, untuk isian yang memakai warna deck dan gambar sendiri.
class DeckScope extends InheritedNotifier<DeckDraft> {
  const DeckScope({super.key, required DeckDraft draft, required this.port, required super.child})
      : super(notifier: draft);

  final HostPort port;

  DeckDraft get draft => notifier!;

  static DeckScope? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<DeckScope>();

  /// Dialog berada di luar halaman, jadi deck-nya harus dibawa.
  static Widget carry(BuildContext from, Widget child) {
    final scope = from.getInheritedWidgetOfExactType<DeckScope>();
    return scope == null ? child : DeckScope(draft: scope.draft, port: scope.port, child: child);
  }
}

/// Warna dari isian, termasuk warna bernama seperti `$utama`.
Color? colorOf(BuildContext context, Object? value) => parseColor(
      colorName(value) == null ? value : DeckScope.of(context)?.draft.colors[colorName(value)],
    );

String? colorName(Object? value) =>
    value is String && value.startsWith(r'$') ? value.substring(1) : null;
