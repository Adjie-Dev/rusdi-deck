import 'dart:math';

import 'package:flutter/material.dart';

import '../lucide.dart';
import '../theme.dart';
import 'catalog.dart';
import 'fields.dart';
import 'presets.dart';

/// Memilih aksi baru: kelompok di kiri, isinya di kanan. Hasilnya nama aksi di host.
Future<String?> pickAction(BuildContext context) =>
    openSheet<String>(context, (_) => const _ActionPicker());

class _ActionPicker extends StatefulWidget {
  const _ActionPicker();

  @override
  State<_ActionPicker> createState() => _ActionPickerState();
}

class _ActionPickerState extends State<_ActionPicker> {
  ActionGroup? _group;
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final matching = [
      for (final e in actionCatalog.entries)
        if ('${e.value.name} ${e.value.about}'.toLowerCase().contains(_query)) e,
    ];
    final shown = [
      for (final e in matching)
        if (_group == null || e.value.group == _group) e,
    ];
    int count(ActionGroup? group) =>
        matching.where((e) => group == null || e.value.group == group).length;
    Widget source(ActionGroup? group) => _Source(
          title: group?.title ?? 'Semua',
          icon: group?.icon ?? Lucide.layers,
          count: count(group),
          selected: group == _group,
          onTap: () => setState(() => _group = group),
        );
    return Sheet(
      title: 'Tambah aksi',
      width: 720,
      height: min(560, MediaQuery.sizeOf(context).height * 0.8),
      padding: const EdgeInsets.only(top: 10),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: SearchBox(hint: 'Cari aksi', onChanged: (q) => setState(() => _query = q)),
          ),
          const SizedBox(height: 13),
          const Divider(),
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  width: 192,
                  child: ListView(
                    padding: const EdgeInsets.all(6),
                    children: [source(null), for (final group in ActionGroup.values) source(group)],
                  ),
                ),
                const VerticalDivider(),
                Expanded(
                  child: shown.isEmpty
                      ? const Nothing(icon: Lucide.search, title: 'Tidak ada aksi yang cocok')
                      : ListView.separated(
                          padding: const EdgeInsets.all(13),
                          itemCount: shown.length,
                          separatorBuilder: (_, _) => const SizedBox(height: 6),
                          itemBuilder: (context, i) => _ActionRow(
                            info: shown[i].value,
                            onTap: () => Navigator.pop(context, shown[i].key),
                          ),
                        ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Source extends StatelessWidget {
  const _Source({
    required this.title,
    required this.icon,
    required this.count,
    required this.selected,
    required this.onTap,
  });

  final String title;
  final IconData icon;
  final int count;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Padding(
      padding: const EdgeInsets.only(bottom: 3),
      child: Near(
        label: '$title, $count aksi',
        selected: selected,
        onTap: onTap,
        builder: (context, near) {
          final color = selected ? c.accent : (near ? c.text : c.muted);
          return Container(
            height: 34,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: selected ? c.accentSoft : (near ? c.hover : null),
              borderRadius: BorderRadius.circular(Corner.medium),
            ),
            child: Row(
              children: [
                Icon(icon, size: 16, color: color),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(title,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontWeight: FontWeight.w600, height: 1.25, color: color)),
                ),
                Text('$count',
                    style: TextStyle(fontSize: TextSize.small, height: 1.25, color: c.faint)),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _ActionRow extends StatelessWidget {
  const _ActionRow({required this.info, required this.onTap});

  final ActionInfo info;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Near(
      label: info.name,
      onTap: onTap,
      builder: (context, near) => Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: near ? c.elevated : c.card,
          borderRadius: BorderRadius.circular(Corner.medium),
          border: Border.all(color: near ? c.accent : c.border),
        ),
        child: Stack(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 13, 10),
              child: Row(
                children: [
                  Icon(info.icon, size: 18, color: info.group.color),
                  const SizedBox(width: 13),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(info.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontSize: TextSize.subtitle,
                                fontWeight: FontWeight.w600,
                                height: 1.25)),
                        const SizedBox(height: 2),
                        Text(info.about,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                fontSize: TextSize.small, height: 1.25, color: c.muted)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Positioned(
              left: 0,
              top: 0,
              bottom: 0,
              width: 3,
              child: ColoredBox(color: info.group.color),
            ),
          ],
        ),
      ),
    );
  }
}
