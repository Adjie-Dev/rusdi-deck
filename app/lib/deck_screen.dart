import 'dart:async';

import 'package:flutter/material.dart';

import 'lucide.dart';
import 'model/deck.dart';
import 'net/host_link.dart';
import 'phone_settings.dart';
import 'sound_finder.dart';
import 'theme.dart';
import 'tiles/feeds.dart';
import 'tiles/tile_face.dart' show Wallpaper;
import 'tiles/tile_grid.dart';

/// Layar penuh berisi grid. Geser ke samping untuk pindah folder.
class DeckScreen extends StatefulWidget {
  const DeckScreen({super.key, required this.link});

  final HostLink link;

  @override
  State<DeckScreen> createState() => _DeckScreenState();
}

class _DeckScreenState extends State<DeckScreen> {
  String? _profileId;
  String? _folderId;
  late final StreamSubscription<Jump> _jumps;

  /// Tampilan sebelum HP pindah profil sendiri, dan profil tujuannya.
  ({String? profile, String? folder, String went})? _before;

  HostLink get link => widget.link;
  List<Profile> get profiles => link.deck!.profiles;
  Profile get profile =>
      profiles.firstWhere((p) => p.id == _profileId, orElse: () => profiles.first);
  List<Folder> get roots => [for (final f in profile.folders) if (f.parent == null) f];
  Folder get folder =>
      profile.folders.firstWhere((f) => f.id == _folderId, orElse: () => roots.first);

  late final AppLifecycleListener _lifecycle;

  /// Nama profil yang baru dibuka dengan dua jari, tampil sebentar.
  String? _named;
  Timer? _naming;

  @override
  void initState() {
    super.initState();
    _jumps = link.jumps.stream.listen(_jump);
    _lifecycle = AppLifecycleListener(onShow: () => setState(() {}));
  }

  @override
  void dispose() {
    _naming?.cancel();
    _lifecycle.dispose();
    _jumps.cancel();
    super.dispose();
  }

  void _jump(Jump jump) {
    if (jump.back) {
      final before = _before;
      _before = null;
      // Kalau profilnya sudah diganti sendiri dengan tangan, biarkan.
      if (before == null || before.went != profile.id) return;
      return setState(() {
        _profileId = before.profile;
        _folderId = before.folder;
      });
    }
    if (jump.folder case final folder?) return _openFolder(folder);
    final next = profiles.where((p) => p.id == jump.profile).firstOrNull;
    if (next == null || next.id == profile.id) return;
    if (jump.auto) {
      _before = (
        profile: _before == null ? _profileId : _before!.profile,
        folder: _before == null ? _folderId : _before!.folder,
        went: next.id,
      );
    }
    setState(() {
      _profileId = next.id;
      _folderId = null;
    });
  }

  /// Folder tujuan boleh ada di profil lain.
  void _openFolder(String id) {
    final here = profile.folders.any((f) => f.id == id);
    final home = here
        ? profile
        : profiles.where((p) => p.folders.any((f) => f.id == id)).firstOrNull ?? profile;
    setState(() {
      _profileId = home.id;
      _folderId = id;
    });
  }

  /// Folder di dalam folder ikut induk teratasnya saat digeser.
  Folder get _root {
    var top = folder;
    for (var i = 0; top.parent != null && i < profile.folders.length; i++) {
      top = profile.folders.firstWhere((f) => f.id == top.parent, orElse: () => top);
    }
    return top;
  }

  void _shift(int by) {
    final all = roots;
    final next = all.indexWhere((f) => f.id == _root.id) + by;
    if (next >= 0 && next < all.length) setState(() => _folderId = all[next].id);
  }

  void _turn(int by) {
    if (profiles.length < 2) return;
    final next = profiles[(profiles.indexOf(profile) + by) % profiles.length];
    _naming?.cancel();
    _naming = Timer(const Duration(milliseconds: 1100), () => setState(() => _named = null));
    setState(() {
      _profileId = next.id;
      _folderId = null;
      _named = next.name;
    });
  }

  @override
  Widget build(BuildContext context) {
    final online = link.state == LinkState.connected;
    final parent = folder.parent;
    if (online) link.see({for (final t in folder.tiles) if (liveKinds.contains(t.kind)) t.kind});
    return PopScope(
      canPop: parent == null,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) setState(() => _folderId = parent);
      },
      child: Scaffold(
        backgroundColor: profile.look.background,
        body: Wallpaper(
          look: profile.look,
          assets: link.feeds.assets,
          child: SafeArea(
            child: LayoutBuilder(
              builder: (context, box) {
                final look = profile.look;
                final wide = box.maxWidth > box.maxHeight;
                final cell = look.cellFor(profile.cols, profile.rows, box.biggest, edges: true);
                final edge = cell * look.gap / GridLook.reference;
                double size(int n) => n * cell + (n + 1) * edge;
                // Tombol menu menempati sisa ruang di samping atau bawah grid, jadi grid tetap besar.
                final spare = wide
                    ? (box.maxWidth - size(profile.cols)) / 2
                    : (box.maxHeight - size(profile.rows)) / 2;
                final reserved = folder.flow || spare < _Controls.thick ? _Controls.thick : 0.0;
                return Stack(
                  children: [
                    Positioned.fill(
                      right: wide ? reserved : 0,
                      bottom: wide ? 0 : reserved,
                      child: DeckSwipe(
                        onFolder: _shift,
                        onProfile: _turn,
                        child: Padding(
                          padding: EdgeInsets.all(folder.flow ? 12 : edge),
                          child: IgnorePointer(
                            ignoring: !online,
                            child: AnimatedOpacity(
                              opacity: online ? 1 : 0.35,
                              duration: const Duration(milliseconds: 150),
                              child: _tiles(),
                            ),
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      left: wide ? null : 0,
                      top: wide ? 0 : null,
                      right: 0,
                      bottom: 0,
                      child: _Controls(
                        upright: wide,
                        folders: roots,
                        selected: _root.id,
                        playing: link.playing.isNotEmpty,
                        onOpen: (id) => setState(() => _folderId = id),
                        onStop: link.stopSounds,
                        onSearch: online ? _search : null,
                        onMenu: _menu,
                      ),
                    ),
                    IgnorePointer(
                      child: Center(
                        child: AnimatedSwitcher(
                          duration: const Duration(milliseconds: 150),
                          child: _named == null ? const SizedBox() : _ProfileName(_named!),
                        ),
                      ),
                    ),
                    if (!online)
                      Center(child: _Offline('${link.host?.name ?? 'PC'} tidak tersambung')),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _tiles() {
    if (folder.flow && folder.tiles.isEmpty) return const _NoSounds();
    return folder.flow
        ? FlowGrid(
            tiles: folder.tiles,
            playing: link.playing,
            actions: link,
            look: profile.look,
          )
        : FixedGrid(
            folder: folder,
            cols: profile.cols,
            rows: profile.rows,
            look: profile.look,
            actions: link,
            vars: link.vars,
            playing: link.playing,
          );
  }

  void _search() => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => SoundFinderPage(link: link, playing: () => link.playing),
        ),
      );

  void _menu() {
    void close(BuildContext context, VoidCallback then) {
      Navigator.pop(context);
      then();
    }

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 8),
              if (profiles.length > 1) ...[
                for (final p in profiles)
                  ListTile(
                    leading: const Icon(Lucide.layoutGrid),
                    title: Text(p.name),
                    trailing: p.id == profile.id
                        ? Icon(Lucide.check, color: context.colors.accent)
                        : null,
                    onTap: () => close(context, () {
                      setState(() {
                        _profileId = p.id;
                        _folderId = null;
                      });
                    }),
                  ),
                const Divider(),
              ],
              ListTile(
                leading: const Icon(Lucide.monitor),
                title: Text(link.host?.name ?? 'PC'),
                subtitle: Text(link.host?.address ?? ''),
              ),
              ListTile(
                leading: const Icon(Lucide.settings),
                title: const Text('Pengaturan'),
                onTap: () => close(
                  context,
                  () => Navigator.of(this.context).push(
                    MaterialPageRoute<void>(builder: (_) => PhoneSettings(link: link)),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Geser satu jari untuk pindah folder, dua jari untuk pindah profil.
class DeckSwipe extends StatefulWidget {
  const DeckSwipe({super.key, required this.onFolder, required this.onProfile, required this.child});

  final ValueChanged<int> onFolder;
  final ValueChanged<int> onProfile;
  final Widget child;

  @override
  State<DeckSwipe> createState() => _DeckSwipeState();
}

class _DeckSwipeState extends State<DeckSwipe> {
  static const _speed = 250.0;
  static const _far = 56.0;

  final _from = <int, Offset>{};
  final _moved = <int, Offset>{};

  /// Dua jari sempat menyentuh, jadi gerakan ini bukan untuk pindah folder.
  bool _two = false;
  bool _done = false;

  void _down(PointerDownEvent event) {
    if (_from.isEmpty) _two = _done = false;
    _from[event.pointer] = event.position;
    if (_from.length > 1) _two = true;
  }

  void _move(PointerMoveEvent event) {
    final from = _from[event.pointer];
    if (from == null) return;
    _moved[event.pointer] = event.position - from;
    if (_done || _from.length != 2 || _moved.length != 2) return;
    final [a, b] = [..._moved.values];
    bool across(Offset by) => by.dx.abs() > _far && by.dx.abs() > by.dy.abs() * 1.5;
    if (!across(a) || !across(b) || a.dx.sign != b.dx.sign) return;
    _done = true;
    widget.onProfile(a.dx < 0 ? 1 : -1);
  }

  void _up(PointerEvent event) {
    _from.remove(event.pointer);
    _moved.remove(event.pointer);
  }

  @override
  Widget build(BuildContext context) => Listener(
        onPointerDown: _down,
        onPointerMove: _move,
        onPointerUp: _up,
        onPointerCancel: _up,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onHorizontalDragEnd: (drag) {
            final speed = drag.primaryVelocity ?? 0;
            if (!_two && speed.abs() > _speed) widget.onFolder(speed < 0 ? 1 : -1);
          },
          child: widget.child,
        ),
      );
}

class _ProfileName extends StatelessWidget {
  const _ProfileName(this.name);

  final String name;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
      decoration: BoxDecoration(
        color: c.elevated,
        borderRadius: BorderRadius.circular(Corner.large),
        border: Border.all(color: c.borderLight),
      ),
      child: Text(name, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
    );
  }
}

/// Titik folder, tombol berhenti, dan menu, di samping atau di bawah grid.
class _Controls extends StatelessWidget {
  const _Controls({
    required this.upright,
    required this.folders,
    required this.selected,
    required this.playing,
    required this.onOpen,
    required this.onStop,
    required this.onSearch,
    required this.onMenu,
  });

  static const thick = 48.0;

  final bool upright;
  final List<Folder> folders;
  final String selected;
  final bool playing;
  final ValueChanged<String> onOpen;
  final VoidCallback onStop;
  final VoidCallback? onSearch;
  final VoidCallback onMenu;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final axis = upright ? Axis.vertical : Axis.horizontal;
    return SizedBox(
      width: upright ? thick : null,
      height: upright ? null : thick,
      child: Flex(
        direction: axis,
        children: [
          // Selagi ada yang berbunyi, tempatnya dipakai tombol berhenti karena lebih mendesak.
          SizedBox.square(
            dimension: thick,
            child: playing
                ? IconButton(
                    tooltip: 'Hentikan semua suara',
                    onPressed: onStop,
                    color: c.danger,
                    icon: Icon(Lucide.circleStop, size: 26, color: c.danger),
                  )
                : IconButton(
                    tooltip: 'Cari suara di PC',
                    onPressed: onSearch,
                    icon: const Icon(Lucide.search, size: 22),
                  ),
          ),
          Expanded(
            child: Center(
              child: SingleChildScrollView(
                scrollDirection: axis,
                child: Flex(
                  direction: axis,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (folders.length > 1)
                      for (final folder in folders)
                        Semantics(
                          button: true,
                          selected: folder.id == selected,
                          label: 'Folder ${folder.name}',
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () => onOpen(folder.id),
                            child: SizedBox(
                              width: upright ? thick : 32,
                              height: upright ? 32 : thick,
                              child: Center(
                                child: AnimatedContainer(
                                  duration: const Duration(milliseconds: 150),
                                  width: !upright && folder.id == selected ? 20 : 8,
                                  height: upright && folder.id == selected ? 20 : 8,
                                  decoration: BoxDecoration(
                                    color: folder.id == selected ? c.accent : c.borderLight,
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                  ],
                ),
              ),
            ),
          ),
          SizedBox.square(
            dimension: thick,
            child: IconButton(
              tooltip: 'Menu',
              onPressed: onMenu,
              icon: const Icon(Lucide.ellipsisVertical, size: 22),
            ),
          ),
        ],
      ),
    );
  }
}

class _Offline extends StatelessWidget {
  const _Offline(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: c.elevated,
        borderRadius: BorderRadius.circular(Corner.large),
        border: Border.all(color: c.borderLight),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Lucide.wifiOff, size: 20, color: c.danger),
          const SizedBox(width: 12),
          Flexible(child: Text('$text. Mencoba lagi…')),
        ],
      ),
    );
  }
}

class _NoSounds extends StatelessWidget {
  const _NoSounds();

  @override
  Widget build(BuildContext context) => Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('Belum ada suara',
                  style: TextStyle(fontSize: 21, fontWeight: FontWeight.w700)),
              const SizedBox(height: 8),
              Text(
                'Ketuk ikon cari, ketik nama suara yang sudah ada di PC, lalu tekan tambah.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 15, height: 1.4, color: context.colors.muted),
              ),
            ],
          ),
        ),
      );
}
