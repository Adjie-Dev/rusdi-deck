import 'package:flutter/material.dart';

import '../lucide.dart';
import '../theme.dart';
import 'draft.dart';
import 'fields.dart';

/// Panel kanan: pohon folder profil yang sedang terbuka.
class FolderPanel extends StatefulWidget {
  const FolderPanel({
    super.key,
    required this.draft,
    required this.onSounds,
    required this.open,
    required this.onToggle,
  });

  final DeckDraft draft;
  final VoidCallback onSounds;
  final bool open;
  final VoidCallback onToggle;

  @override
  State<FolderPanel> createState() => _FolderPanelState();
}

class _FolderPanelState extends State<FolderPanel> {
  final _closed = <String>{};

  DeckDraft get draft => widget.draft;

  Future<void> _create() async {
    final name = await askName(context, 'Folder baru', hint: 'Nama folder');
    if (name != null) draft.openFolder(draft.addFolder(name));
  }

  @override
  Widget build(BuildContext context) {
    final toggle = IconButton(
      tooltip: widget.open ? 'Lipat daftar folder' : 'Buka daftar folder',
      onPressed: widget.onToggle,
      icon: Icon(widget.open ? Lucide.chevronRight : Lucide.chevronLeft),
    );
    return Container(
      width: widget.open ? 207 : 43,
      color: context.colors.panel,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: 46,
            child: widget.open
                ? Row(
                    children: [
                      const SizedBox(width: 13),
                      const Expanded(child: Caption('Folder', padding: EdgeInsets.zero)),
                      toggle,
                      const SizedBox(width: 8),
                    ],
                  )
                : Center(child: toggle),
          ),
          const Divider(),
          if (widget.open) ...[
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(6),
                children: [
                  ..._branch(null, 0),
                  _Row(icon: Lucide.megaphone, name: 'Soundboard', onTap: widget.onSounds),
                ],
              ),
            ),
            const Divider(),
            Padding(
              padding: const EdgeInsets.all(6),
              child: OutlinedButton.icon(
                onPressed: _create,
                icon: const Icon(Lucide.plus),
                label: const Text('Folder baru'),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Iterable<Widget> _branch(String? parent, int depth) sync* {
    for (final folder in draft.folders.where((f) => f['parent'] == parent)) {
      final String id = folder['id'];
      final parentOfSome = draft.folders.any((f) => f['parent'] == id);
      final open = !_closed.contains(id);
      yield _Row(
        icon: open && parentOfSome ? Lucide.folderOpen : Lucide.folder,
        name: folder['name'],
        indent: depth * 14,
        selected: id == draft.folder['id'],
        first: id == draft.folders.first['id'],
        open: parentOfSome ? open : null,
        onToggle: () => setState(() => open ? _closed.add(id) : _closed.remove(id)),
        onTap: () => draft.openFolder(id),
        menu: () => _menu(folder),
      );
      if (open && depth < 8) yield* _branch(id, depth + 1);
    }
  }

  List<MenuEntry?> _menu(Json folder) => [
        MenuEntry('Ganti nama', () async {
          final name = await askName(context, 'Ganti nama folder', start: folder['name']);
          if (name != null) draft.renameFolder(folder['id'], name);
        }, icon: Lucide.pencil),
        MenuEntry('Tambah folder di dalamnya', () async {
          final name = await askName(context, 'Folder di dalam ${folder['name']}');
          if (name != null) _addInside(folder['id'], name);
        }, icon: Lucide.folderPlus),
        if (folder['parent'] == null && folder != draft.folders.first)
          MenuEntry('Jadikan folder awal', () => draft.makeFirst(folder['id']),
              icon: Lucide.star),
        null,
        MenuEntry('Hapus', () {
          if (!draft.removeFolder(folder['id'])) {
            say(context, 'Harus ada minimal satu folder.');
          }
        }, icon: Lucide.trash2, danger: true),
      ];

  /// Folder dalam hanya bisa dibuka lewat tombol, jadi tombolnya langsung dibuatkan.
  void _addInside(String parent, String name) {
    draft.openFolder(parent);
    final id = draft.addFolder(name, parent: parent);
    final placed = draft.add({
      'props': {'label': name, 'icon': 'folder', 'color': '#475569'},
      'triggers': {
        'tap': [
          {
            'action': 'go',
            'args': {'folder': id}
          }
        ]
      },
    });
    if (!placed) say(context, 'Grid penuh, jadi tombol ke folder $name belum dibuat.');
  }
}

class _Row extends StatelessWidget {
  const _Row({
    required this.icon,
    required this.name,
    required this.onTap,
    this.selected = false,
    this.first = false,
    this.indent = 0,
    this.open,
    this.onToggle,
    this.menu,
  });

  final IconData icon;
  final String name;
  final VoidCallback onTap;
  final bool selected;

  /// Folder yang terbuka saat HP tersambung.
  final bool first;
  final double indent;

  /// `null` kalau tidak ada folder di dalamnya.
  final bool? open;
  final VoidCallback? onToggle;
  final List<MenuEntry?> Function()? menu;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Stack(
        alignment: Alignment.centerLeft,
        children: [
          Near(
            label: name,
            selected: selected,
            onTap: onTap,
            onMenu: menu == null ? null : (at) => openMenu(context, menu!(), at: at),
            builder: (context, near) {
              final color = selected ? c.accent : (near ? c.text : c.muted);
              return Container(
                height: 36,
                padding: EdgeInsets.fromLTRB(36 + indent, 0, 8, 0),
                decoration: BoxDecoration(
                  color: selected ? c.accentSoft : (near ? c.hover : Colors.transparent),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  children: [
                    Icon(icon, size: 18, color: color),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(name,
                          overflow: TextOverflow.ellipsis,
                          style:
                              TextStyle(fontWeight: FontWeight.w600, height: 1.25, color: color)),
                    ),
                    if (near && menu != null)
                      Builder(
                        builder: (context) => IconButton(
                          tooltip: 'Atur folder',
                          constraints: const BoxConstraints.tightFor(width: 22, height: 22),
                          onPressed: () => openMenu(context, menu!()),
                          icon: const Icon(Lucide.ellipsis),
                        ),
                      )
                    else if (first)
                      Tooltip(
                        message: 'Terbuka saat HP tersambung',
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          child: Icon(Lucide.star, size: 14, color: color),
                        ),
                      ),
                  ],
                ),
              );
            },
          ),
          if (open != null)
            Positioned(
              left: 8 + indent,
              child: IconButton(
                tooltip: open! ? 'Lipat' : 'Buka',
                constraints: const BoxConstraints.tightFor(width: 22, height: 22),
                onPressed: onToggle,
                iconSize: 14,
                icon: Icon(open! ? Lucide.chevronDown : Lucide.chevronRight),
              ),
            ),
        ],
      ),
    );
  }
}
