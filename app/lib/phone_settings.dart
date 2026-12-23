import 'package:flutter/material.dart';

import 'card_group.dart';
import 'desk_mode.dart';
import 'lucide.dart';
import 'net/device.dart';
import 'net/host_link.dart';
import 'theme.dart';

class PhoneSettings extends StatelessWidget {
  const PhoneSettings({super.key, required this.link});

  final HostLink link;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: link,
        builder: (context, _) {
          final c = context.colors;
          return Scaffold(
            body: SafeArea(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 560),
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                    children: [
                      Row(
                        children: [
                          IconButton(
                            tooltip: 'Kembali',
                            onPressed: () => Navigator.pop(context),
                            icon: Icon(Lucide.arrowLeft, color: c.text),
                          ),
                          const SizedBox(width: 6),
                          const Text('Pengaturan',
                              style: TextStyle(fontSize: 19, fontWeight: FontWeight.w600)),
                        ],
                      ),
                      CardGroup(title: 'Tampilan', children: [
                        _Pick(
                          title: 'Tema',
                          value: '${link.prefs['mode'] ?? 'pc'}',
                          options: const {
                            'pc': 'Sama dengan pengaturan di PC',
                            'dark': 'Gelap',
                            'light': 'Terang',
                          },
                          onChanged: (v) => link.setPref('mode', v),
                        ),
                        _Pick(
                          title: 'Putar layar',
                          value: '${link.prefs['rotation'] ?? 'auto'}',
                          options: const {
                            'auto': 'Otomatis',
                            'landscape': 'Selalu mendatar',
                            'portrait': 'Selalu tegak',
                          },
                          onChanged: (v) => link.setPref('rotation', v),
                        ),
                      ]),
                      CardGroup(title: 'Deck', children: [
                        SwitchListTile(
                          title: const Text('Getar'),
                          subtitle: const Text('Bergetar saat widget ditekan.'),
                          value: link.prefs['vibrate'] != false,
                          onChanged: (on) => link.setPref('vibrate', on),
                        ),
                      ]),
                      CardGroup(title: 'Layar utama HP', children: [
                        ListTile(
                          title: const Text('Pasang tombol suara'),
                          subtitle: const Text('Widget untuk membunyikan suara tanpa membuka aplikasi.'),
                          onTap: () async {
                            final messenger = ScaffoldMessenger.of(context);
                            if (await Device.pinWidget()) return;
                            messenger.showSnackBar(const SnackBar(
                              content: Text('Tahan layar utama HP, pilih Widget, lalu cari Rusdi Deck.'),
                            ));
                          },
                        ),
                      ]),
                      CardGroup(title: 'Saat di meja', children: [
                        _Pick(
                          title: 'Redup kalau tidak disentuh',
                          value: '${link.prefs['dim'] ?? 5}',
                          options: DeskPrefs.afterChoices,
                          onChanged: (v) => link.setPref('dim', int.parse(v)),
                        ),
                        _Pick(
                          title: 'Yang tampil selagi redup',
                          value: '${link.prefs['rest'] ?? 'clock'}',
                          options: DeskPrefs.restChoices,
                          onChanged: (v) => link.setPref('rest', v),
                        ),
                        _Pick(
                          title: 'Seberapa redup',
                          value: '${link.prefs['dimLevel'] ?? 10}',
                          options: DeskPrefs.levelChoices,
                          onChanged: (v) => link.setPref('dimLevel', int.parse(v)),
                        ),
                        _Brightness(link: link),
                      ]),
                      if (link.host case final host?)
                        CardGroup(title: 'Koneksi', children: [
                          ListTile(
                            title: Text(host.name),
                            subtitle: Text('${host.address}:${host.port}'),
                          ),
                          ListTile(
                            title: Text('Lupakan PC ini', style: TextStyle(color: c.danger)),
                            subtitle: const Text('HP perlu disambungkan ulang dengan kode.'),
                            onTap: () {
                              Navigator.pop(context);
                              link.forget();
                            },
                          ),
                        ]),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      );
}

/// Kecerahan layar selama Rusdi Deck terbuka.
class _Brightness extends StatelessWidget {
  const _Brightness({required this.link});

  final HostLink link;

  @override
  Widget build(BuildContext context) {
    final own = link.prefs['brightness'] as num?;
    return Column(
      children: [
        SwitchListTile(
          title: const Text('Kecerahan sendiri'),
          subtitle: Text(own == null ? 'Sekarang mengikuti setelan HP.' : '${own.round()}%'),
          value: own != null,
          onChanged: (on) => link.setPref('brightness', on ? 60 : null),
        ),
        if (own != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
            child: Slider(
              value: own.toDouble().clamp(1, 100),
              min: 1,
              max: 100,
              semanticFormatterCallback: (v) => '${v.round()} persen',
              onChanged: (v) => link.setPref('brightness', v.round()),
            ),
          ),
      ],
    );
  }
}

class _Pick extends StatelessWidget {
  const _Pick({
    required this.title,
    required this.value,
    required this.options,
    required this.onChanged,
  });

  final String title;
  final String value;
  final Map<String, String> options;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) => ListTile(
        title: Text(title),
        subtitle: Text(options[value] ?? value),
        onTap: () async {
          final picked = await showDialog<String>(
            context: context,
            builder: (context) => SimpleDialog(
              title: Text(title),
              children: [
                for (final MapEntry(:key, value: name) in options.entries)
                  ListTile(
                    title: Text(name),
                    trailing: key == value
                        ? Icon(Lucide.check, color: context.colors.accent)
                        : null,
                    onTap: () => Navigator.pop(context, key),
                  ),
              ],
            ),
          );
          if (picked != null) onChanged(picked);
        },
      );
}
