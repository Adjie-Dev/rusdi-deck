part of 'settings_page.dart';

/// Login Discord memakai aplikasi milik pengguna sendiri di Developer Portal.
class _Discord extends StatefulWidget {
  const _Discord({required this.port});

  final HostPort port;

  @override
  State<_Discord> createState() => _DiscordState();
}

class _DiscordState extends State<_Discord> {
  static const _portal = 'https://discord.com/developers/applications';
  static const _back = 'http://127.0.0.1';

  String _client = '';
  String _secret = '';
  bool _waiting = false;
  String? _problem;

  HostPort get port => widget.port;

  Future<void> _connect() async {
    setState(() {
      _waiting = true;
      _problem = null;
    });
    final problem = await port.ask('discord_login', {'client': _client.trim(), 'secret': _secret.trim()});
    if (!mounted) return;
    setState(() {
      _waiting = false;
      _problem = problem is String && problem.isNotEmpty ? problem : null;
    });
  }

  Future<void> _leave() async {
    final sure = await confirm(
      context,
      title: 'Putuskan Discord?',
      text: 'Kunci loginnya dihapus dari PC ini. Akun Discord tidak berubah.',
      action: 'Putuskan',
    );
    if (sure) port.send({'t': 'discord_logout'});
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    if (port.info['discord'] == true) {
      return _Card(
        title: 'Tersambung',
        about: 'Kuncinya disimpan terenkripsi di PC ini, dan perintahnya langsung ke aplikasi Discord di sini.',
        action: SmallButton(label: 'Putuskan', icon: Lucide.link2Off, onTap: _leave),
        children: [
          Text('Tambahkan widget dan tombol dari bagian Discord di daftar widget.',
              style: TextStyle(color: c.muted)),
        ],
      );
    }
    final ready = _client.trim().isNotEmpty && _secret.trim().isNotEmpty && !_waiting;
    return _Card(
      title: 'Sambungkan Discord',
      about: 'Cukup sekali. Supaya tombolnya tahu keadaan mic yang sebenarnya, '
          'Discord meminta aplikasi atas nama akun kamu sendiri.',
      children: [
        _Line(
          title: '1. Buat aplikasi',
          about: 'Klik New Application. Namanya bebas, misalnya Rusdi Deck.',
          child: SmallButton(label: 'Buka', icon: Lucide.externalLink, onTap: () => _browse(port, _portal)),
        ),
        _Line(
          title: '2. Isi Redirects',
          about: 'Di menu OAuth2, klik Add Redirect, tempel $_back, lalu Save Changes.',
          child: SmallButton(
            label: 'Salin alamat',
            icon: Lucide.copy,
            onTap: () async {
              await Clipboard.setData(const ClipboardData(text: _back));
              if (context.mounted) say(context, 'Alamat disalin.');
            },
          ),
        ),
        const _Line(
          title: '3. Salin kuncinya ke sini',
          about: 'Masih di menu OAuth2: Client ID, dan Client Secret setelah klik Reset Secret.',
          child: SizedBox(),
        ),
        Row(
          children: [
            Expanded(
              child: Labeled(
                'Client ID',
                child: TextBox(
                  value: _client,
                  hint: 'Angka saja',
                  onChanged: (text) => setState(() => _client = text),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Labeled(
                'Client Secret',
                child: TextBox(
                  value: _secret,
                  hidden: true,
                  onChanged: (text) => setState(() => _secret = text),
                ),
              ),
            ),
          ],
        ),
        _Line(
          title: '4. Beri izin',
          about: _waiting
              ? 'Lihat jendela Discord, lalu klik Authorize.'
              : 'Discord harus terbuka. Izinnya muncul di jendela Discord.',
          child: FilledButton(
            onPressed: ready ? _connect : null,
            child: Text(_waiting ? 'Menunggu…' : 'Sambungkan'),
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

/// Soundboard yang ikut terdengar di mic Discord atau game lewat kabel suara maya.
class _ToMic extends StatefulWidget {
  const _ToMic({required this.port});

  final HostPort port;

  @override
  State<_ToMic> createState() => _ToMicState();
}

class _ToMicState extends State<_ToMic> {
  static const _site = 'https://vb-audio.com/Cable/';

  Json? _found;
  Json? _dragged;

  HostPort get port => widget.port;
  Json get _route => _dragged ?? (port.info['to_mic'] as Map? ?? const {}).cast();

  @override
  void initState() {
    super.initState();
    _look();
  }

  Future<void> _look() async {
    final found = await port.ask('list_cables');
    if (mounted) setState(() => _found = (found as Map? ?? const {}).cast());
  }

  void _save(Json changes) {
    final next = {..._route, ...changes};
    setState(() => _dragged = null);
    port.send({'t': 'set_to_mic', 'route': next});
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final found = _found;
    if (found == null) return const Center(child: CircularProgressIndicator());
    final cables = (found['cables'] as List? ?? const []).cast<Map<dynamic, dynamic>>();
    final mics = (found['mics'] as List? ?? const []).cast<Map<dynamic, dynamic>>();
    if (cables.isEmpty) {
      return _Card(
        title: 'Pasang kabel suara maya dulu',
        about: 'Windows butuh mic buatan supaya suara dari sini bisa masuk ke Discord atau game. '
            'VB-CABLE gratis dan cukup dipasang sekali.',
        children: [
          _Line(
            title: '1. Pasang VB-CABLE',
            about: 'Buka isi zip-nya, jalankan VBCABLE_Setup_x64 sebagai administrator, lalu nyalakan ulang PC.',
            child: SmallButton(label: 'Buka', icon: Lucide.externalLink, onTap: () => _browse(port, _site)),
          ),
          _Line(
            title: '2. Kembali ke sini',
            about: 'Kabelnya dikenali sendiri setelah PC menyala lagi.',
            child: SmallButton(label: 'Cek lagi', icon: Lucide.rotateCw, onTap: _look),
          ),
        ],
      );
    }
    final cable = cables.where((x) => x['id'] == _route['cable']).firstOrNull ?? cables.first;
    double volume(String key, double start) => ((_route[key] as num? ?? start) * 100).toDouble();
    Widget level(String label, String key, double start) => Amount(
          label: label,
          value: volume(key, start),
          max: 150,
          unit: '%',
          onChanged: (v) => setState(() => _dragged = {..._route, key: v / 100}),
          onDone: (v) => _save({key: v / 100}),
        );
    return _Card(
      title: 'Suara ke mic',
      about: 'Mic dan soundboard dicampur, lalu dikirim ke ${cable['mic']}.',
      action: Toggle(
        label: 'Kirim soundboard ke mic',
        value: _route['on'] == true,
        onChanged: (on) => _save({'on': on, 'cable': cable['id']}),
      ),
      children: [
        const SizedBox(height: 6),
        if (cables.length > 1)
          Labeled(
            'Kabel',
            child: Choice(
              value: cable['id'] as String,
              options: {for (final x in cables) x['id'] as String: x['name'] as String},
              onChanged: (id) => _save({'cable': id}),
            ),
          ),
        Labeled(
          'Mic kamu',
          child: Choice(
            value: _route['mic'] as String? ?? '',
            options: {
              '': 'Ikuti mic utama Windows',
              for (final x in mics)
                if (x['name'] != cable['mic']) x['id'] as String: x['name'] as String,
            },
            onChanged: (id) => _save({'mic': id == '' ? null : id}),
          ),
        ),
        level('Keras mic', 'mic_volume', 1),
        level('Keras soundboard di mic', 'sound_volume', 0.7),
        Text(
          'Di Discord atau game, pilih mic ${cable['mic']}. Matikan peredam bising di Discord, '
          'karena bisa memotong suara selain orang bicara. '
          'Selama Rusdi Deck ditutup, mic itu diam.',
          style: TextStyle(fontSize: TextSize.small, color: c.muted),
        ),
      ],
    );
  }
}
