part of 'settings_page.dart';

/// Tempat live dan aplikasi rekamnya. Semuanya boleh dikosongkan.
class _LiveSettings extends StatelessWidget {
  const _LiveSettings({required this.port});

  final HostPort port;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _Card(
            title: 'OBS dan Streamlabs',
            about: 'Streamlabs langsung dikenali. Di OBS, buka Tools, WebSocket Server Settings, '
                'lalu centang Enable WebSocket server. Port dan sandinya dibaca sendiri dari setelan OBS di PC ini.',
            children: [],
          ),
          _Twitch(port: port),
          _YouTube(port: port),
          _LiveFields(
            port: port,
            from: 'kick',
            title: 'Kick',
            about: 'Untuk jumlah penonton dan judul. Isi chat Kick belum bisa ditampilkan: '
                'Kick hanya mengirimnya ke server yang terbuka di internet.',
            filled: '${(port.info['live'] as Map?)?['kick']?['channel'] ?? ''}',
            page: 'https://kick.com/settings/developer',
            steps: 'Di halaman Developer Kick, buat aplikasi, lalu salin Client ID dan Client Secret-nya. '
                'Kick meminta 2FA menyala dulu.',
            fields: const {
              'channel': ('Channel', 'Nama atau alamatnya'),
              'client': ('Client ID', null),
              'secret': ('Client Secret', null),
            },
          ),
          _LiveFields(
            port: port,
            from: 'rumble',
            title: 'Rumble',
            about: 'Chat, rant, penonton, dan pengikut.',
            filled: (port.info['live'] as Map?)?['rumble'] == true ? 'tersambung' : '',
            page: 'https://rumble.com/account/livestream-api',
            steps: 'Salin alamat dari halaman Live Stream API di akun Rumble. Kuncinya ada di alamat itu, jadi jangan dibagikan.',
            fields: const {'url': ('Alamat API', 'Disalin dari halaman itu')},
          ),
          const _Card(
            title: 'TikTok',
            about: 'TikTok tidak membuka chat dan jumlah penontonnya untuk aplikasi lain. '
                'TikTok LIVE Studio tetap bisa dikendalikan lewat tombol keyboard: '
                'atur pintasannya di sana, lalu pakai widget Tombol keyboard di sini.',
            children: [],
          ),
        ],
      );
}

/// Menunggu jawaban PC sambil menunjukkan masalahnya.
mixin _Asking<T extends StatefulWidget> on State<T> {
  bool waiting = false;
  String? problem;

  Future<bool> askPort(HostPort port, String what, Json more) async {
    setState(() {
      waiting = true;
      problem = null;
    });
    final answer = await port.ask(what, more);
    if (!mounted) return false;
    setState(() {
      waiting = false;
      problem = answer is String && answer.isNotEmpty ? answer : null;
    });
    return problem == null;
  }

  Widget trouble(BuildContext context) => problem == null
      ? const SizedBox()
      : Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(problem!, style: TextStyle(color: context.colors.danger)),
        );
}

class _Twitch extends StatefulWidget {
  const _Twitch({required this.port});

  final HostPort port;

  @override
  State<_Twitch> createState() => _TwitchState();
}

class _TwitchState extends State<_Twitch> with _Asking {
  static const _portal = 'https://dev.twitch.tv/console/apps/create';

  String? _channel;
  String _client = '';

  HostPort get port => widget.port;

  @override
  Widget build(BuildContext context) {
    final now = ((port.info['live'] as Map?)?['twitch'] as Map? ?? const {}).cast<String, dynamic>();
    final saved = now['channel'] as String? ?? '';
    final channel = _channel ?? saved;
    if (now['login'] == true) {
      return _Card(
        title: 'Twitch: $saved',
        about: 'Chat, penonton, pengikut, dan tombol Twitch siap dipakai.',
        action: SmallButton(
          label: 'Putuskan',
          icon: Lucide.link2Off,
          onTap: () => port.send({'t': 'live_logout', 'from': 'twitch'}),
        ),
        children: const [],
      );
    }
    return _Card(
      title: 'Twitch',
      about: 'Chat cukup dengan nama channel. Penonton, pengikut baru, clip, dan ganti judul butuh login.',
      children: [
        const SizedBox(height: 8),
        Labeled(
          'Channel',
          child: Row(
            children: [
              Expanded(
                child: TextBox(
                  value: channel,
                  hint: 'Nama atau alamatnya',
                  onChanged: (text) => setState(() => _channel = text),
                ),
              ),
              const SizedBox(width: 10),
              OutlinedButton(
                onPressed: waiting || channel.trim() == saved
                    ? null
                    : () async {
                        final done = await askPort(port, 'live_set', {
                          'from': 'twitch',
                          'fields': {'channel': channel.trim()},
                        });
                        if (done && mounted) setState(() => _channel = null);
                      },
                child: const Text('Simpan'),
              ),
            ],
          ),
        ),
        _Line(
          title: 'Login (boleh dilewati)',
          about: 'Buat aplikasi di Twitch dengan OAuth Redirect http://localhost dan Client Type Public, '
              'lalu salin Client ID-nya. Twitch meminta 2FA menyala dulu.',
          child: SmallButton(label: 'Buka', icon: Lucide.externalLink, onTap: () => _browse(port, _portal)),
        ),
        Row(
          children: [
            Expanded(
              child: TextBox(
                value: _client,
                hint: 'Client ID',
                label: 'Client ID Twitch',
                onChanged: (text) => setState(() => _client = text),
              ),
            ),
            const SizedBox(width: 10),
            FilledButton(
              onPressed: waiting || _client.trim().isEmpty
                  ? null
                  : () => askPort(port, 'live_login', {'from': 'twitch', 'client': _client.trim()}),
              child: Text(waiting ? 'Lihat browser…' : 'Login'),
            ),
          ],
        ),
        trouble(context),
      ],
    );
  }
}

class _YouTube extends StatefulWidget {
  const _YouTube({required this.port});

  final HostPort port;

  @override
  State<_YouTube> createState() => _YouTubeState();
}

class _YouTubeState extends State<_YouTube> with _Asking {
  static const _library = 'https://console.cloud.google.com/apis/library/youtube.googleapis.com';

  HostPort get port => widget.port;

  Future<void> _connect() async {
    var path = '';
    // Berkas yang sudah dipakai kalender tidak perlu dipilih lagi.
    if (port.info['calendar'] != true) {
      final picked = await port.ask('pick_file');
      if (picked is! String || !mounted) return;
      path = picked;
    }
    await askPort(port, 'live_login', {'from': 'youtube', 'path': path});
  }

  @override
  Widget build(BuildContext context) {
    final known = port.info['calendar'] == true;
    if ((port.info['live'] as Map?)?['youtube'] == true) {
      return _Card(
        title: 'YouTube tersambung',
        about: 'Siaran yang sedang jalan dicari sendiri. Izinnya hanya membaca.',
        action: SmallButton(
          label: 'Putuskan',
          icon: Lucide.link2Off,
          onTap: () => port.send({'t': 'live_logout', 'from': 'youtube'}),
        ),
        children: const [],
      );
    }
    return _Card(
      title: 'YouTube',
      about: 'Chat, Super Chat, dan penonton dari siaran milik sendiri.',
      children: [
        _Line(
          title: '1. Nyalakan YouTube Data API',
          about: known
              ? 'Di proyek Google Cloud yang sama dengan Google Calendar, klik Enable.'
              : 'Di proyek Google Cloud, klik Enable, lalu buat OAuth client jenis Desktop.',
          child: SmallButton(label: 'Buka', icon: Lucide.externalLink, onTap: () => _browse(port, _library)),
        ),
        _Line(
          title: '2. Beri izin',
          about: known ? 'Memakai berkas OAuth yang sudah dipilih untuk kalender.' : 'Pilih berkas JSON OAuth client-nya.',
          child: FilledButton(
            onPressed: waiting ? null : _connect,
            child: Text(waiting ? 'Lihat browser…' : 'Sambungkan'),
          ),
        ),
        trouble(context),
      ],
    );
  }
}

/// Platform yang cukup diisi kunci dari halaman developernya.
class _LiveFields extends StatefulWidget {
  const _LiveFields({
    required this.port,
    required this.from,
    required this.title,
    required this.about,
    required this.filled,
    required this.page,
    required this.steps,
    required this.fields,
  });

  final HostPort port;
  final String from;
  final String title;
  final String about;

  /// Kosong kalau belum tersambung.
  final String filled;
  final String page;
  final String steps;
  final Map<String, (String, String?)> fields;

  @override
  State<_LiveFields> createState() => _LiveFieldsState();
}

class _LiveFieldsState extends State<_LiveFields> with _Asking {
  final _values = <String, String>{};

  @override
  Widget build(BuildContext context) {
    final port = widget.port;
    if (widget.filled.isNotEmpty) {
      return _Card(
        title: '${widget.title}: ${widget.filled}',
        about: widget.about,
        action: SmallButton(
          label: 'Putuskan',
          icon: Lucide.link2Off,
          onTap: () => port.send({'t': 'live_logout', 'from': widget.from}),
        ),
        children: const [],
      );
    }
    final ready = widget.fields.keys.every((key) => (_values[key] ?? '').trim().isNotEmpty);
    return _Card(
      title: widget.title,
      about: widget.about,
      children: [
        _Line(
          title: 'Ambil kuncinya',
          about: widget.steps,
          child: SmallButton(label: 'Buka', icon: Lucide.externalLink, onTap: () => _browse(port, widget.page)),
        ),
        for (final MapEntry(:key, value: (label, hint)) in widget.fields.entries)
          Labeled(
            label,
            child: TextBox(
              value: _values[key] ?? '',
              hint: hint,
              hidden: key == 'secret' || key == 'url',
              onChanged: (text) => setState(() => _values[key] = text),
            ),
          ),
        Align(
          alignment: Alignment.centerRight,
          child: FilledButton(
            onPressed: waiting || !ready
                ? null
                : () async {
                    final done = await askPort(port, 'live_set', {
                      'from': widget.from,
                      'fields': {for (final e in _values.entries) e.key: e.value.trim()},
                    });
                    if (done) _values.clear();
                  },
            child: Text(waiting ? 'Memeriksa…' : 'Sambungkan'),
          ),
        ),
        trouble(context),
      ],
    );
  }
}
