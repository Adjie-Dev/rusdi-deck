import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../lucide.dart';
import '../theme.dart';
import 'add_phone.dart';
import 'draft.dart';
import 'fields.dart';
import 'host_port.dart';
import 'pickers.dart';

part 'discord_settings.dart';
part 'live_settings.dart';

enum SettingsPart {
  look('Tampilan', Lucide.sun, 'Umum'),
  startup('Windows', Lucide.power, 'Umum'),
  toMic('Suara ke mic', Lucide.mic, 'Umum'),
  backup('Cadangan', Lucide.archive, 'Umum'),
  phones('HP', Lucide.smartphone, 'Koneksi'),
  calendar('Google Calendar', Lucide.calendar, 'Koneksi'),
  discord('Discord', Lucide.headphones, 'Koneksi'),
  live('Live streaming', Lucide.radio, 'Koneksi'),
  about('Tentang', Lucide.info, 'Lainnya');

  const SettingsPart(this.title, this.icon, this.group);

  final String title;
  final IconData icon;
  final String group;
}

/// Pengaturan terbuka di atas halaman yang sedang dipakai.
Future<void> openSettings(BuildContext context, HostPort port, SettingsPart part) =>
    openSheet<void>(context, (_) => _Settings(port: port, start: part));

class _Settings extends StatefulWidget {
  const _Settings({required this.port, required this.start});

  final HostPort port;
  final SettingsPart start;

  @override
  State<_Settings> createState() => _SettingsState();
}

class _SettingsState extends State<_Settings> {
  late SettingsPart _part = widget.start;

  HostPort get port => widget.port;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Dialog(
      clipBehavior: Clip.antiAlias,
      insetPadding: const EdgeInsets.symmetric(horizontal: 64, vertical: 40),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1146, maxHeight: 716),
        child: ListenableBuilder(
          listenable: port,
          builder: (context, _) => Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                width: 205,
                color: c.panel,
                child: ListView(
                  padding: const EdgeInsets.all(10),
                  children: [
                    const Padding(
                      padding: EdgeInsets.fromLTRB(10, 10, 10, 13),
                      child: Text('Pengaturan',
                          style: TextStyle(
                              fontSize: TextSize.heading,
                              fontWeight: FontWeight.w600,
                              height: 1.25)),
                    ),
                    for (final part in SettingsPart.values) ...[
                      if (part.index == 0 ||
                          SettingsPart.values[part.index - 1].group != part.group)
                        Caption(part.group, padding: const EdgeInsets.fromLTRB(10, 10, 10, 3)),
                      _PartRow(
                        part: part,
                        selected: part == _part,
                        onTap: () => setState(() => _part = part),
                      ),
                    ],
                  ],
                ),
              ),
              const VerticalDivider(),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 13, 20, 13),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(_part.title,
                                style: const TextStyle(
                                    fontSize: TextSize.heading,
                                    fontWeight: FontWeight.w600,
                                    height: 1.25)),
                          ),
                          IconButton(
                            tooltip: 'Tutup (Esc)',
                            onPressed: () => Navigator.pop(context),
                            iconSize: 18,
                            icon: const Icon(Lucide.x),
                          ),
                        ],
                      ),
                    ),
                    const Divider(),
                    Expanded(
                      child: ListView(
                        key: ValueKey(_part),
                        padding: const EdgeInsets.all(20),
                        children: switch (_part) {
                          SettingsPart.look => _look(c),
                          SettingsPart.startup => _startup(),
                          SettingsPart.backup => [_Backups(port: port)],
                          SettingsPart.phones => _phones(c),
                          SettingsPart.calendar => [_Calendar(port: port)],
                          SettingsPart.discord => [_Discord(port: port)],
                          SettingsPart.live => [_LiveSettings(port: port)],
                          SettingsPart.toMic => [_ToMic(port: port)],
                          SettingsPart.about => _about(c),
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _look(AppColors c) {
    final look = port.look;
    final mode = c.dark ? 'dark' : 'light';
    final own = (look[mode] as Map? ?? const {}).cast<String, dynamic>();
    void paint(String name, String color) => port.setLook({
          ...look,
          mode: {...own, name: color}..removeWhere((_, v) => v == ''),
        });
    return [
      _Card(
        title: 'Tema',
        about: 'Berlaku di PC ini dan di HP.',
        children: [
          _Line(
            title: 'Mode',
            about: 'Terang, gelap, atau ikut Windows.',
            child: Segments(
              value: look['mode'] ?? 'system',
              stretch: false,
              icons: const {'light': Lucide.sun, 'dark': Lucide.moon},
              options: const {'light': 'Terang', 'dark': 'Gelap', 'system': 'Ikut Windows'},
              onChanged: (v) => port.setLook({...look, 'mode': v}),
            ),
          ),
        ],
      ),
      _Card(
        title: c.dark ? 'Warna mode gelap' : 'Warna mode terang',
        about: 'Klik warnanya untuk mengganti. Hasilnya langsung terlihat di sini dan di HP.',
        action: SmallButton(
          label: 'Kembalikan semua',
          icon: Lucide.rotateCcw,
          onTap: own.isEmpty ? null : () => port.setLook({...look}..remove(mode)),
        ),
        children: [
          const SizedBox(height: 6),
          LayoutBuilder(
            builder: (context, box) {
              final columns = box.maxWidth > 680 ? 3 : 2;
              return Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final MapEntry(key: name, value: title) in colorNames.entries)
                    SizedBox(
                      width: (box.maxWidth - 6 * (columns - 1)) / columns,
                      child: _ColorCard(
                        title: title,
                        color: c[name],
                        own: own[name] != null,
                        onChanged: (color) => paint(name, color),
                      ),
                    ),
                ],
              );
            },
          ),
        ],
      ),
    ];
  }

  List<Widget> _startup() => [
        _Card(
          title: 'Mulai',
          about: 'Perilaku Rusdi Deck saat Windows menyala.',
          children: [
            _Line(
              title: 'Jalan sendiri saat Windows menyala',
              about: 'HP langsung tersambung tanpa membuka aplikasi ini dulu.',
              child: Toggle(
                label: 'Jalan sendiri saat Windows menyala',
                value: port.info['autostart'] == true,
                onChanged: (on) => port.send({'t': 'set_autostart', 'on': on}),
              ),
            ),
          ],
        ),
      ];

  List<Widget> _phones(AppColors c) {
    final online = port.info['online'] as int? ?? 0;
    return [
      _Card(
        title: 'HP yang diizinkan',
        about: online == 0 ? 'Belum ada yang tersambung.' : '$online tersambung sekarang.',
        action: FilledButton.icon(
          onPressed: () => showAddPhone(context, port),
          icon: const Icon(Lucide.plus),
          label: const Text('Tambah HP'),
        ),
        children: [
          if (port.devices.isEmpty)
            const Nothing(
              icon: Lucide.smartphone,
              title: 'Belum ada HP',
              text: 'Klik Tambah HP untuk memasang aplikasinya dan menyambungkan.',
            ),
          for (final Json device in port.devices)
            _Line(
              title: device['name'],
              child: SmallButton(
                label: 'Cabut izin',
                icon: Lucide.link2Off,
                onTap: () async {
                  final sure = await confirm(
                    context,
                    title: 'Cabut izin ${device['name']}?',
                    text: 'HP itu langsung terputus dan harus disambungkan ulang dengan kode.',
                    action: 'Cabut izin',
                  );
                  if (sure) port.send({'t': 'remove_device', 'id': device['id']});
                },
              ),
            ),
        ],
      ),
    ];
  }

  List<Widget> _about(AppColors c) => [
        _Card(
          title: 'Rusdi Deck',
          about: 'Versi ${port.info['version'] ?? ''}',
          children: [
            const SizedBox(height: 10),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(18),
                  child: Image.asset('assets/logo.webp', width: 96),
                ),
                const SizedBox(width: 20),
                Expanded(
                  child: Text(
                    'Tombol dan Soundboard jalan lewat WiFi rumah, tanpa akun dan tanpa server luar.\n\n'
                    'Ikon dari Lucide (lisensi ISC).',
                    style: TextStyle(color: c.muted),
                  ),
                ),
              ],
            ),
          ],
        ),
      ];
}

/// Cadangan harian deck, dan tombol untuk kembali ke salah satunya.
class _Backups extends StatefulWidget {
  const _Backups({required this.port});

  final HostPort port;

  @override
  State<_Backups> createState() => _BackupsState();
}

class _BackupsState extends State<_Backups> {
  Json? _all;
  bool _busy = false;

  HostPort get port => widget.port;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final all = await port.ask('list_backups');
    if (mounted && all is Map) setState(() => _all = all.cast());
  }

  Future<dynamic> _run(String what, [Json more = const {}]) async {
    setState(() => _busy = true);
    final done = await port.ask(what, more);
    if (!mounted) return done;
    setState(() => _busy = false);
    await _load();
    return done;
  }

  Future<void> _now() async {
    final made = await _run('back_up');
    if (made == false && mounted) {
      say(context, 'Belum ada yang berubah sejak cadangan terakhir.');
    }
  }

  Future<void> _restore(Json backup) async {
    final sure = await confirm(
      context,
      title: 'Kembali ke ${_when(backup)}?',
      text: 'Deck, script, tampilan, dan daftar suara diganti dengan isi cadangan itu. '
          'Keadaan sekarang dicadangkan dulu, jadi masih bisa dibatalkan dari sini. '
          'HP yang sudah diizinkan dan login kalender tidak ikut berubah.',
      action: 'Kembalikan',
    );
    if (!sure) return;
    final done = await _run('restore', {'name': backup['name']});
    if (done == true && mounted) say(context, 'Deck sudah kembali ke ${_when(backup)}.');
  }

  static String _when(Json backup) {
    final at = DateTime.fromMillisecondsSinceEpoch((backup['at'] as int) * 1000);
    String two(int n) => '$n'.padLeft(2, '0');
    return '${at.day}/${at.month}/${at.year} ${two(at.hour)}.${two(at.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    final items = (_all?['items'] as List? ?? const []).cast<Json>();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Card(
          title: 'Tempat menyimpan',
          about: 'Pilih folder OneDrive atau disk lain supaya aman kalau PC ini rusak.',
          children: [
            _Line(
              title: _all?['dir'] ?? 'Memuat…',
              child: Row(
                children: [
                  SmallButton(
                    label: 'Ganti folder',
                    icon: Lucide.folderOpen,
                    onTap: _busy ? null : () => _run('backup_dir', {'reset': false}),
                  ),
                  const SizedBox(width: 6),
                  SquareButton(
                    icon: Lucide.rotateCcw,
                    tooltip: 'Folder bawaan',
                    size: 28,
                    onTap: _busy ? null : () => _run('backup_dir', {'reset': true}),
                  ),
                ],
              ),
            ),
          ],
        ),
        _Card(
          title: 'Cadangan',
          about: 'Dibuat sendiri tiap hari kalau ada yang berubah. 20 terakhir disimpan.',
          action: FilledButton.icon(
            onPressed: _busy ? null : _now,
            icon: const Icon(Lucide.archive),
            label: const Text('Cadangkan sekarang'),
          ),
          children: [
            if (_all != null && items.isEmpty)
              const Nothing(
                icon: Lucide.archive,
                title: 'Belum ada cadangan',
                text: 'Yang pertama dibuat sendiri hari ini, atau klik Cadangkan sekarang.',
              ),
            for (final item in items)
              _Line(
                title: _when(item),
                about: '${item['profiles']} profil, ${item['tiles']} widget',
                child: SmallButton(
                  label: 'Kembalikan',
                  icon: Lucide.rotateCcw,
                  onTap: _busy ? null : () => _restore(item),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

/// Membuka alamat di browser utama PC.
void _browse(HostPort port, String url) => port.send({
      't': 'test',
      'steps': [
        {
          'action': 'open',
          'args': {'target': url}
        },
      ],
    });

/// Login Google Calendar memakai OAuth client milik pengguna sendiri.
class _Calendar extends StatefulWidget {
  const _Calendar({required this.port});

  final HostPort port;

  @override
  State<_Calendar> createState() => _CalendarState();
}

class _CalendarState extends State<_Calendar> {
  static const _console = 'https://console.cloud.google.com';
  static const _steps = [
    ('Buat proyek', 'Namanya bebas, misalnya Rusdi Deck.', '$_console/projectcreate'),
    (
      'Nyalakan Google Calendar API',
      'Pilih proyek tadi, lalu klik Enable.',
      '$_console/apis/library/calendar-json.googleapis.com'
    ),
    (
      'Isi halaman izin',
      'Pilih External. Setelah selesai, buka Audience lalu klik Publish app. '
          'Tanpa itu login habis setiap 7 hari.',
      '$_console/auth/overview'
    ),
    (
      'Buat client',
      'Klik Create client, pilih Desktop app, lalu langsung unduh berkas JSON. '
          'Google hanya menampilkannya sekali.',
      '$_console/auth/clients'
    ),
  ];

  bool _waiting = false;
  String? _problem;

  HostPort get port => widget.port;

  Future<void> _connect() async {
    final path = await port.ask('pick_file');
    if (path is! String || !mounted) return;
    setState(() {
      _waiting = true;
      _problem = null;
    });
    final problem = await port.ask('calendar_login', {'path': path});
    if (!mounted) return;
    setState(() {
      _waiting = false;
      _problem = problem is String && problem.isNotEmpty ? problem : null;
    });
  }

  Future<void> _leave() async {
    final sure = await confirm(
      context,
      title: 'Putuskan Google Calendar?',
      text: 'Kunci loginnya dihapus dari PC ini. Acara di Google tidak berubah.',
      action: 'Putuskan',
    );
    if (sure) port.send({'t': 'calendar_logout'});
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    if (port.info['calendar'] == true) {
      return _Card(
        title: 'Tersambung',
        about: 'Rusdi Deck hanya bisa membaca acara. Kuncinya disimpan terenkripsi di PC ini.',
        action: SmallButton(label: 'Putuskan', icon: Lucide.link2Off, onTap: _leave),
        children: [
          Text('Tambahkan widget dari Kalender di daftar widget.', style: TextStyle(color: c.muted)),
        ],
      );
    }
    return _Card(
      title: 'Sambungkan Google Calendar',
      about: 'Cukup sekali. Kuncinya milik akun Google kamu sendiri, tanpa server perantara.',
      children: [
        for (final (i, (title, about, url)) in _steps.indexed)
          _Line(
            title: '${i + 1}. $title',
            about: about,
            child: SmallButton(label: 'Buka', icon: Lucide.externalLink, onTap: () => _browse(port, url)),
          ),
        _Line(
          title: '${_steps.length + 1}. Pilih berkas JSON tadi',
          about: _waiting
              ? 'Menunggu izin di browser. Kalau muncul peringatan belum diverifikasi, '
                  'klik Advanced lalu lanjutkan.'
              : 'Browser terbuka untuk memberi izin membaca kalender.',
          child: FilledButton(
            onPressed: _waiting ? null : _connect,
            child: Text(_waiting ? 'Menunggu…' : 'Pilih berkas'),
          ),
        ),
        if (_problem != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(_problem!, style: TextStyle(color: c.danger)),
          ),
      ],
    );
  }
}

class _PartRow extends StatelessWidget {
  const _PartRow({required this.part, required this.selected, required this.onTap});

  final SettingsPart part;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Padding(
      padding: const EdgeInsets.only(bottom: 3),
      child: Near(
        label: part.title,
        selected: selected,
        onTap: onTap,
        builder: (context, near) {
          final color = selected ? c.accent : (near ? c.text : c.muted);
          return Container(
            height: 31,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: selected ? c.accentSoft : (near ? c.hover : null),
              borderRadius: BorderRadius.circular(Corner.medium),
            ),
            child: Row(
              children: [
                Icon(part.icon, size: 18, color: color),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(part.title,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: TextSize.subtitle,
                          fontWeight: FontWeight.w600,
                          height: 1.25,
                          color: color)),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.title, required this.about, required this.children, this.action});

  final String title;
  final String about;
  final Widget? action;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Container(
      margin: const EdgeInsets.only(bottom: 13),
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: c.panel,
        borderRadius: BorderRadius.circular(Corner.large),
        border: Border.all(color: c.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
                        style: const TextStyle(
                            fontSize: TextSize.heading,
                            fontWeight: FontWeight.w600,
                            height: 1.25)),
                    const SizedBox(height: 3),
                    Text(about, style: TextStyle(fontSize: TextSize.small, color: c.faint)),
                  ],
                ),
              ),
              if (action != null) ...[const SizedBox(width: 13), action!],
            ],
          ),
          const SizedBox(height: 6),
          ...children,
        ],
      ),
    );
  }
}

class _Line extends StatelessWidget {
  const _Line({required this.title, required this.child, this.about});

  final String title;
  final String? about;
  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w600)),
                  if (about != null)
                    Text(about!,
                        style:
                            TextStyle(fontSize: TextSize.small, color: context.colors.faint)),
                ],
              ),
            ),
            const SizedBox(width: 13),
            child,
          ],
        ),
      );
}

class _ColorCard extends StatelessWidget {
  const _ColorCard({
    required this.title,
    required this.color,
    required this.own,
    required this.onChanged,
  });

  final String title;
  final Color color;

  /// Sudah diganti dari warna bawaan.
  final bool own;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Near(
      label: '$title ${colorHex(color)}',
      onTap: () => openColors(context, color, onChanged),
      builder: (context, near) => Container(
        height: 52,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: c.background,
          borderRadius: BorderRadius.circular(Corner.large),
          border: Border.all(color: near ? c.accent : c.border),
        ),
        child: Row(
          children: [
            ColorChip(color, size: 28),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: TextSize.small, fontWeight: FontWeight.w600, height: 1.25)),
                  const SizedBox(height: 3),
                  Text(colorHex(color),
                      style: TextStyle(
                          fontFamily: monoFont,
                          fontSize: TextSize.small,
                          height: 1.25,
                          color: c.faint)),
                ],
              ),
            ),
            if (own)
              IconButton(
                tooltip: 'Warna bawaan',
                onPressed: () => onChanged(''),
                icon: const Icon(Lucide.rotateCcw, size: 14),
              ),
          ],
        ),
      ),
    );
  }
}
