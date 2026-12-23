import 'package:flutter/material.dart';

import 'theme.dart';

/// Kelompok baris dalam satu kartu di HP, dengan judul kecil di atasnya.
class CardGroup extends StatelessWidget {
  const CardGroup({super.key, this.title, required this.children});

  final String? title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (title != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 20, 4, 8),
            child: Text(title!,
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: c.accent)),
          ),
        Material(
          color: c.panel,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(Corner.large),
            side: BorderSide(color: c.border),
          ),
          child: Column(
            children: [
              for (final (i, child) in children.indexed) ...[if (i > 0) const Divider(), child],
            ],
          ),
        ),
      ],
    );
  }
}
