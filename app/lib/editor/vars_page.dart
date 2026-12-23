import 'package:flutter/material.dart';

import '../lucide.dart';
import '../theme.dart';
import '../tiles/template.dart';
import 'catalog.dart';
import 'draft.dart';
import 'fields.dart';
import 'host_port.dart';
import 'presets.dart';

enum _Source {
  all('Semua variabel', Lucide.layers),
  own('Buatan sendiri', Lucide.pencil),
  pc('Dari PC', Lucide.monitor);

  const _Source(this.title, this.icon);

  final String title;
  final IconData icon;
}

/// Nilai yang bisa dipakai di tulisan, syarat, dan aksi.
class VarsPage extends StatefulWidget {
  const VarsPage({super.key, required this.draft, required this.port});

  final DeckDraft draft;
  final HostPort port;

  @override
  State<VarsPage> createState() => _VarsPageState();
}

class _VarsPageState extends State<VarsPage> {
  _Source _source = _Source.all;
  String _query = '';

  HostPort get port => widget.port;

  Future<void> _create() async {
    final name = await askName(context, 'Variabel baru', hint: 'skor, mode, nama lagu');
    if (name != null) port.send({'t': 'set_var', 'name': name, 'value': 0});
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    bool matches(String name, String about) =>
        '$name $about'.toLowerCase().contains(_query);
    final own = [
      for (final name in port.ownVars.keys) if (matches(name, '')) name,
    ];
    final builtIn = [
      for (final e in builtInVars.entries) if (matches(e.key, e.value)) e,
    ];
    final counts = {
      _Source.all: port.ownVars.length + builtInVars.length,
      _Source.own: port.ownVars.length,
      _Source.pc: builtInVars.length,
    };
    final showOwn = _source != _Source.pc && own.isNotEmpty;
    final showPc = _source != _Source.own && builtIn.isNotEmpty;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          width: 260,
          color: c.panel,
          child: ListView(
            padding: const EdgeInsets.all(13),
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text('Variabel',
                        style: TextStyle(
                            fontSize: TextSize.title, fontWeight: FontWeight.w700, height: 1.25)),
                  ),
                  SquareButton(
                    icon: Lucide.plus,
                    tooltip: 'Variabel baru',
                    filled: true,
                    onTap: _create,
                  ),
                ],
              ),
              const SizedBox(height: 13),
              for (final source in _Source.values)
                _SourceRow(
                  source: source,
                  count: counts[source]!,
                  selected: source == _source,
                  onTap: () => setState(() => _source = source),
                ),
              const SizedBox(height: 13),
              Text(
                'Tulis {{nama}} di tulisan widget atau isian aksi untuk memakai nilainya.',
                style: TextStyle(fontSize: TextSize.small, color: c.faint),
              ),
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
                    Text(_source.title,
                        style: const TextStyle(
                            fontSize: TextSize.heading, fontWeight: FontWeight.w600)),
                    const Spacer(),
                    SizedBox(
                      width: 260,
                      child: SearchBox(
                        hint: 'Cari variabel',
                        autofocus: false,
                        onChanged: (q) => setState(() => _query = q),
                      ),
                    ),
                  ],
                ),
              ),
              const Divider(),
              Expanded(
                child: !showOwn && !showPc
                    ? _query.isNotEmpty
                        ? const Nothing(icon: Lucide.search, title: 'Tidak ada yang cocok')
                        : Nothing(
                            icon: Lucide.braces,
                            title: 'Belum ada variabel sendiri',
                            text: 'Dipakai misalnya untuk skor, mode kerja, atau penghitung.',
                            action: FilledButton.icon(
                              onPressed: _create,
                              icon: const Icon(Lucide.plus),
                              label: const Text('Variabel baru'),
                            ),
                          )
                    : ListenableBuilder(
                        listenable: port.live,
                        builder: (context, _) => ListView(
                          padding: const EdgeInsets.fromLTRB(20, 13, 20, 26),
                          children: [
                            if (showOwn) ...[
                              const Caption('Buatan sendiri'),
                              _Rows([for (final name in own) _own(name)]),
                              const SizedBox(height: 20),
                            ],
                            if (showPc) ...[
                              const Caption('Dari PC'),
                              _Rows([
                                for (final MapEntry(key: name, value: about) in builtIn)
                                  _VarRow(
                                    name: name,
                                    about: about,
                                    kind: name == 'bisu' ? _Kind.yesNo : _Kind.number,
                                    trailing: Text(
                                      plain(port.live.vars[name]),
                                      style: const TextStyle(fontFamily: monoFont),
                                    ),
                                  ),
                              ]),
                            ],
                          ],
                        ),
                      ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _own(String name) {
    final value = port.live.vars[name] ?? port.ownVars[name];
    return _VarRow(
      name: name,
      kind: switch (value) {
        num() => _Kind.number,
        bool() => _Kind.yesNo,
        _ => _Kind.text,
      },
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 200,
            child: TextBox(
              label: 'Nilai $name',
              value: '${value ?? ''}',
              mono: true,
              onChanged: (text) => port.send({
                't': 'set_var',
                'name': name,
                'value': num.tryParse(text.trim()) ?? text,
              }),
            ),
          ),
          const SizedBox(width: 6),
          IconButton(
            tooltip: 'Hapus $name',
            onPressed: () => port.send({'t': 'remove_var', 'name': name}),
            icon: const Icon(Lucide.trash2),
          ),
        ],
      ),
    );
  }
}

enum _Kind {
  number('Angka', Color(0xFF86EFAC), Color(0xFF16A34A)),
  text('Teks', Color(0xFFA5B4FC), Color(0xFF4F46E5)),
  yesNo('Ya/tidak', Color(0xFFFCD34D), Color(0xFFB45309));

  const _Kind(this.title, this.night, this.day);

  final String title;
  final Color night;
  final Color day;
}

class _SourceRow extends StatelessWidget {
  const _SourceRow({
    required this.source,
    required this.count,
    required this.selected,
    required this.onTap,
  });

  final _Source source;
  final int count;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Padding(
      padding: const EdgeInsets.only(bottom: 3),
      child: Near(
        label: '${source.title}, $count',
        selected: selected,
        onTap: onTap,
        builder: (context, near) {
          final color = selected ? c.accent : (near ? c.text : c.muted);
          return Container(
            height: 36,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: selected ? c.accentSoft : (near ? c.hover : null),
              borderRadius: BorderRadius.circular(Corner.medium),
            ),
            child: Row(
              children: [
                Icon(source.icon, size: 16, color: color),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(source.title,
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

class _Rows extends StatelessWidget {
  const _Rows(this.children);

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Container(
        decoration: BoxDecoration(
          color: context.colors.panel,
          borderRadius: BorderRadius.circular(Corner.large),
          border: Border.all(color: context.colors.border),
        ),
        child: Column(
          children: [
            for (final (i, child) in children.indexed) ...[if (i > 0) const Divider(), child],
          ],
        ),
      );
}

class _VarRow extends StatelessWidget {
  const _VarRow({required this.name, required this.kind, required this.trailing, this.about});

  final String name;
  final String? about;
  final _Kind kind;
  final Widget trailing;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final tint = c.dark ? kind.night : kind.day;
    return Container(
      constraints: const BoxConstraints(minHeight: 54),
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(name,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontFamily: monoFont, fontWeight: FontWeight.w700, height: 1.25)),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: tint.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(Corner.small),
                      ),
                      child: Text(kind.title,
                          style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              height: 1.25,
                              color: tint)),
                    ),
                  ],
                ),
                if (about != null)
                  Text(about!, style: TextStyle(fontSize: TextSize.small, color: c.faint)),
              ],
            ),
          ),
          const SizedBox(width: 13),
          trailing,
        ],
      ),
    );
  }
}
