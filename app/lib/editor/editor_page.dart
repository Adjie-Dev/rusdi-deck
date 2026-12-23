import 'dart:async';

import 'package:flutter/material.dart';

import '../lucide.dart';
import '../theme.dart';
import '../tiles/feeds.dart';
import 'auto_page.dart';
import 'deck_view.dart';
import 'draft.dart';
import 'fields.dart';
import 'host_port.dart';
import 'palette.dart';
import 'settings_page.dart';
import 'share_profile.dart';
import 'sounds_page.dart';
import 'vars_page.dart';

enum _Place {
  deck('Deck', Lucide.layoutGrid),
  sounds('Soundboard', Lucide.megaphone),
  auto('Otomatis', Lucide.zap),
  vars('Variabel', Lucide.braces);

  const _Place(this.title, this.icon);

  final String title;
  final IconData icon;
}

/// Kerangka aplikasi: bilah atas, menu kiri, isi, dan bilah status.
class EditorPage extends StatefulWidget {
  const EditorPage({super.key, required this.port});

  final HostPort port;

  @override
  State<EditorPage> createState() => _EditorPageState();
}

class _EditorPageState extends State<EditorPage> {
  late final DeckDraft _draft =
      DeckDraft(onSave: (deck) => widget.port.send({'t': 'save', 'deck': deck}));
  late final List<StreamSubscription<String>> _streams;
  _Place _place = _Place.deck;
  bool _wide = true;

  HostPort get port => widget.port;

  @override
  void initState() {
    super.initState();
    port.addListener(_received);
    _draft.addListener(_changed);
    _streams = [
      port.notices.listen((text) {
        if (mounted) say(context, text);
      }),
      port.jumps.listen((folder) {
        if (_draft.ready && _draft.locked) _draft.openFolder(folder);
      }),
    ];
    _received();
  }

  @override
  void dispose() {
    port.removeListener(_received);
    for (final stream in _streams) {
      stream.cancel();
    }
    _draft.dispose();
    super.dispose();
  }

  void _received() {
    if (port.info['deck'] case final Json deck) _draft.load(deck);
    setState(() {});
  }

  void _changed() => setState(() {});

  void _go(_Place place) {
    // Menekan Deck saat widget sedang diubah berarti kembali ke grid.
    if (place == _Place.deck && _place == place && _draft.editing) _draft.closeTile();
    setState(() => _place = place);
  }

  void _settings([SettingsPart part = SettingsPart.look]) => openSettings(context, port, part);

  /// Hanya widget yang sedang tampil yang datanya diambil PC.
  Set<String> get _visible {
    // Daftar jalur suara dan kalender dibutuhkan pilihan aksi dan pemicunya.
    if (_place == _Place.auto) return const {'mixer'};
    if (_place != _Place.deck) return const {};
    // Editor tombol selalu butuh daftar jalur suara untuk pilihan aksinya.
    if (_draft.editing && _draft.tile != null) return {'mixer', _draft.tile!['kind']};
    return {for (final Json t in _draft.folder['tiles']) if (liveKinds.contains(t['kind'])) t['kind']};
  }

  @override
  Widget build(BuildContext context) {
    if (port.state == PortState.denied) {
      return const _Message(
        'Jendela ini sudah tidak berlaku',
        'Tutup, lalu buka lagi dari ikon Rusdi Deck di dekat jam Windows.',
      );
    }
    if (!_draft.ready) {
      return _Message(
        port.state == PortState.offline ? 'Rusdi Deck tidak jalan' : 'Memuat…',
        port.state == PortState.offline ? 'Jalankan Rusdi Deck di PC ini.' : '',
      );
    }
    port.see(_visible);
    return DeckScope(
      draft: _draft,
      port: port,
      child: Scaffold(
        body: Column(
          children: [
            _TopBar(
              draft: _draft,
              port: port,
              online: port.info['online'] as int? ?? 0,
              onToggleNav: () => setState(() => _wide = !_wide),
              onPhones: () => _settings(SettingsPart.phones),
            ),
            const Divider(),
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _Nav(
                    wide: _wide,
                    place: _place,
                    onGo: _go,
                    onPhones: () => _settings(SettingsPart.phones),
                    onSettings: _settings,
                  ),
                  const VerticalDivider(),
                  Expanded(child: _body()),
                ],
              ),
            ),
            const Divider(),
            _StatusBar(port: port, saving: _draft.saving),
          ],
        ),
      ),
    );
  }

  Widget _body() => switch (_place) {
        _Place.deck => DeckView(draft: _draft, port: port, onSounds: () => _go(_Place.sounds)),
        _Place.sounds => SoundsPage(draft: _draft, port: port),
        _Place.auto => AutoPage(draft: _draft, port: port),
        _Place.vars => VarsPage(draft: _draft, port: port),
      };
}

class _TopBar extends StatelessWidget {
  const _TopBar({
    required this.draft,
    required this.port,
    required this.online,
    required this.onToggleNav,
    required this.onPhones,
  });

  final DeckDraft draft;
  final HostPort port;
  final int online;
  final VoidCallback onToggleNav;
  final VoidCallback onPhones;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Container(
      height: 51,
      width: double.infinity,
      color: c.panel,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Positioned(
            left: 19,
            child: IconButton(
              tooltip: 'Lebar menu',
              onPressed: onToggleNav,
              iconSize: 20,
              icon: const Icon(Lucide.panelLeft),
            ),
          ),
          SizedBox(width: 288, child: _ProfilePicker(draft: draft, port: port)),
          Positioned(
            right: 13,
            child: IconButton(
              tooltip: online == 0 ? 'Belum ada HP tersambung' : '$online HP tersambung',
              onPressed: onPhones,
              iconSize: 20,
              icon: Icon(
                online == 0 ? Lucide.wifiOff : Lucide.wifi,
                color: online == 0 ? null : c.accent,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ProfilePicker extends StatelessWidget {
  const _ProfilePicker({required this.draft, required this.port});

  final DeckDraft draft;
  final HostPort port;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final String name = draft.profile['name'];
    return Near(
      label: 'Profil $name',
      onTap: () => openMenu(context, _entries(context), stretch: true),
      builder: (context, near) => Container(
        height: controlHeight,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: c.background,
          borderRadius: BorderRadius.circular(Corner.medium),
          border: Border.all(color: near ? c.borderLight : c.border),
        ),
        child: Row(
          children: [
            Container(
              width: 21,
              height: 21,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: c.accentSoft,
                borderRadius: BorderRadius.circular(Corner.small),
                border: Border.all(color: c.accent),
              ),
              child: Text(
                name.characters.first.toUpperCase(),
                style: TextStyle(
                    fontSize: TextSize.small,
                    fontWeight: FontWeight.w600,
                    height: 1,
                    color: c.accent),
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(name,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w600, height: 1.25)),
            ),
            Icon(Lucide.chevronDown, size: 14, color: c.faint),
          ],
        ),
      ),
    );
  }

  List<MenuEntry?> _entries(BuildContext context) => [
        for (final profile in draft.profiles)
          MenuEntry(
            profile['name'],
            () => draft.openProfile(profile['id']),
            checked: profile['id'] == draft.profile['id'],
          ),
        null,
        MenuEntry('Profil baru', () async {
          final name = await askName(context, 'Profil baru', hint: 'Kerja, game, streaming');
          if (name != null) draft.addProfile(name);
        }, icon: Lucide.plus),
        MenuEntry('Ganti nama profil ini', () async {
          final name = await askName(context, 'Ganti nama profil', start: draft.profile['name']);
          if (name != null) draft.renameProfile(name);
        }, icon: Lucide.pencil),
        MenuEntry('Pindah otomatis menurut aplikasi', () => editProfileApps(context, draft, port),
            icon: Lucide.zap),
        null,
        MenuEntry('Simpan profil ke berkas', () => saveProfileFile(context, draft, port),
            icon: Lucide.upload),
        MenuEntry('Ambil profil dari berkas', () => openProfileFile(context, draft, port),
            icon: Lucide.download),
        if (draft.profiles.length > 1)
          MenuEntry('Hapus profil ini', () async {
            final sure = await confirm(
              context,
              title: 'Hapus profil ${draft.profile['name']}?',
              text: 'Semua folder dan widget di dalamnya ikut terhapus. '
                  'Bisa dikembalikan dengan Ctrl+Z selama jendela ini masih terbuka.',
              action: 'Hapus profil',
            );
            if (sure) draft.removeProfile();
          }, icon: Lucide.trash2, danger: true),
      ];
}

class _Nav extends StatelessWidget {
  const _Nav({
    required this.wide,
    required this.place,
    required this.onGo,
    required this.onPhones,
    required this.onSettings,
  });

  final bool wide;
  final _Place place;
  final ValueChanged<_Place> onGo;
  final VoidCallback onPhones;
  final VoidCallback onSettings;

  @override
  Widget build(BuildContext context) {
    Widget group(List<Widget> items) => Padding(
          padding: const EdgeInsets.all(6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (i, item) in items.indexed) ...[
                if (i > 0) const SizedBox(height: 3),
                item,
              ],
            ],
          ),
        );
    Widget page(_Place p) => _NavItem(
          title: p.title,
          icon: p.icon,
          wide: wide,
          selected: p == place,
          onTap: () => onGo(p),
        );
    const line = Divider(indent: 6, endIndent: 6);
    return AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      curve: Curves.easeOut,
      width: wide ? 219 : 68,
      color: context.colors.panel,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          group([page(_Place.deck), page(_Place.sounds)]),
          line,
          group([page(_Place.auto), page(_Place.vars)]),
          const Spacer(),
          line,
          group([
            _NavItem(title: 'HP', icon: Lucide.smartphone, wide: wide, onTap: onPhones),
            _NavItem(title: 'Pengaturan', icon: Lucide.settings, wide: wide, onTap: onSettings),
          ]),
        ],
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  const _NavItem({
    required this.title,
    required this.icon,
    required this.wide,
    required this.onTap,
    this.selected = false,
  });

  final String title;
  final IconData icon;
  final bool wide;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final item = Near(
      label: title,
      selected: selected,
      onTap: onTap,
      builder: (context, near) {
        final color = selected ? c.accent : (near ? c.text : c.muted);
        return Container(
          height: 44,
          decoration: BoxDecoration(
            color: selected ? c.accentSoft : (near ? c.hover : Colors.transparent),
            borderRadius: BorderRadius.circular(Corner.medium),
          ),
          child: Stack(
            alignment: Alignment.centerLeft,
            children: [
              if (selected)
                Container(
                  width: 3,
                  height: 22,
                  decoration: BoxDecoration(
                    color: c.accent,
                    borderRadius: const BorderRadius.horizontal(right: Radius.circular(3)),
                  ),
                ),
              Positioned(left: 16, child: Icon(icon, size: 20, color: color)),
              Positioned(
                left: 51,
                right: 0,
                child: Text(
                  title,
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.clip,
                  style: TextStyle(fontWeight: FontWeight.w600, height: 1.25, color: color),
                ),
              ),
            ],
          ),
        );
      },
    );
    return wide ? item : Tooltip(message: title, child: item);
  }
}

class _StatusBar extends StatelessWidget {
  const _StatusBar({required this.port, required this.saving});

  final HostPort port;
  final bool saving;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final (status, color) = switch (port.state) {
      PortState.online when saving => ('Menyimpan…', c.faint),
      PortState.online => ('Tersimpan', c.faint),
      _ => ('Rusdi Deck tidak jalan. Perubahan belum tersimpan.', c.danger),
    };
    TextStyle style(Color color) =>
        TextStyle(fontSize: TextSize.small, height: 1.25, color: color);
    return Container(
      height: 24,
      color: c.panel,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: Row(
        children: [
          Text('Versi ${port.info['version'] ?? ''}', style: style(c.faint)),
          const Spacer(),
          Text(status, style: style(color)),
        ],
      ),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message(this.title, this.text);

  final String title;
  final String text;

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(18),
                child: Image.asset('assets/logo.webp', width: 96),
              ),
              const SizedBox(height: 20),
              Text(title,
                  style: const TextStyle(fontSize: TextSize.title, fontWeight: FontWeight.w700)),
              Text(text,
                  style: TextStyle(fontSize: TextSize.subtitle, color: context.colors.muted)),
            ],
          ),
        ),
      );
}
