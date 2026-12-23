import 'package:flutter/material.dart';

import 'card_group.dart';
import 'lucide.dart';
import 'net/host_link.dart';
import 'phone_settings.dart';
import 'theme.dart';

class ConnectScreen extends StatelessWidget {
  const ConnectScreen({super.key, required this.link});

  final HostLink link;

  @override
  Widget build(BuildContext context) => link.state == LinkState.pairing
      ? Scaffold(body: SafeArea(child: Center(child: _Pairing(link: link))))
      : _connections(context);

  Widget _connections(BuildContext context) {
    final c = context.colors;
    final hosts = link.found.values.toList()..sort((a, b) => a.name.compareTo(b.name));
    return Scaffold(
      floatingActionButton: FilledButton.icon(
        onPressed: () => _enterAddress(context),
        style: ButtonStyle(
          minimumSize: const WidgetStatePropertyAll(Size(0, 52)),
          shape: WidgetStatePropertyAll(
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
        ),
        icon: const Icon(Lucide.plus),
        label: const Text('Tambah koneksi'),
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Rusdi Deck', style: TextStyle(fontSize: 14, color: c.muted)),
                          const Text('Koneksi',
                              style: TextStyle(
                                  fontSize: 22, fontWeight: FontWeight.w700, height: 1.25)),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Pengaturan',
                      onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(builder: (_) => PhoneSettings(link: link)),
                      ),
                      icon: const Icon(Lucide.settings),
                    ),
                  ],
                ),
                if (link.problem case final problem?)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 16, 4, 0),
                    child: Text(problem, style: TextStyle(color: c.danger)),
                  ),
                if (hosts.isNotEmpty)
                  CardGroup(title: 'Ditemukan', children: [
                    for (final pc in hosts)
                      ListTile(
                        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
                        leading: const Icon(Lucide.monitor),
                        title: Text(pc.name),
                        subtitle: Text('${pc.address}:${pc.port}'),
                        trailing: Text('Sambungkan',
                            style: TextStyle(
                                fontSize: 14, fontWeight: FontWeight.w600, color: c.accent)),
                        onTap: () => link.pair(pc.address, pc.port),
                      ),
                  ]),
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 20, 4, 0),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(top: 1),
                        child: Icon(Lucide.wifi, size: 18, color: c.muted),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Mencari di jaringan lokal. Rusdi Deck harus jalan di PC yang satu WiFi.',
                          style: TextStyle(fontSize: 14, color: c.muted),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _enterAddress(BuildContext context) async {
    var address = '';
    final picked = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Tambah koneksi'),
        content: TextField(
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          onChanged: (text) => address = text,
          onSubmitted: (text) => Navigator.pop(context, text),
          decoration: const InputDecoration(labelText: 'Alamat IP PC', hintText: '192.168.1.10'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Batal')),
          FilledButton(
            onPressed: () => Navigator.pop(context, address),
            child: const Text('Sambungkan'),
          ),
        ],
      ),
    );
    if (picked != null && picked.trim().isNotEmpty) link.pair(picked.trim(), defaultPort);
  }
}

class _Pairing extends StatelessWidget {
  const _Pairing({required this.link});

  final HostLink link;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final code = link.code;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(code == null ? 'Menghubungi PC…' : 'Cocokkan kode ini dengan yang di PC',
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w600)),
          const SizedBox(height: 16),
          SizedBox(
            height: 80,
            child: code == null
                ? const Center(child: CircularProgressIndicator())
                : FittedBox(
                    child: Text(
                      '${code.substring(0, 3)} ${code.substring(3)}',
                      style: TextStyle(
                        fontSize: 72,
                        fontWeight: FontWeight.w700,
                        height: 1.1,
                        color: c.accent,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
          ),
          const SizedBox(height: 16),
          Text(code == null ? '' : 'Kalau sama, klik Yes di PC. Cukup sekali ini.',
              textAlign: TextAlign.center, style: TextStyle(color: c.muted)),
          const SizedBox(height: 16),
          TextButton(onPressed: link.cancelPairing, child: const Text('Batal')),
        ],
      ),
    );
  }
}
