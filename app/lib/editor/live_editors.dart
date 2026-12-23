import 'package:flutter/material.dart';

import '../lucide.dart';
import '../sound_finder.dart';
import '../theme.dart';
import '../tiles/chat_face.dart';
import '../tiles/limits_face.dart';
import '../tiles/mixer_face.dart';
import '../tiles/timer_face.dart';
import '../tiles/todo_face.dart';
import 'draft.dart';
import 'fields.dart';
import 'host_port.dart';
import 'pickers.dart';
import 'settings_page.dart';
import 'tile_editor.dart';

/// Isi widget limit AI: sumber, bentuk, dan batas warnanya.
class LimitsEditor extends StatelessWidget {
  const LimitsEditor({super.key, required this.draft});

  final DeckDraft draft;

  @override
  Widget build(BuildContext context) {
    final Json props = draft.tile!['props'];
    Widget limit(String key, String name, double start) => Expanded(
          child: Labeled(
            name,
            child: TextBox(
              value: '${props[key] ?? start.round()}',
              onChanged: (text) => draft.setProps({key: num.tryParse(text)}, merge: key),
            ),
          ),
        );
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Panel(
        padding: const EdgeInsets.fromLTRB(13, 13, 13, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Caption('Limit AI'),
            Row(
              children: [
                Expanded(
                  child: Labeled(
                    'Yang dipantau',
                    child: Segments(
                      value: props['source'] ?? '',
                      options: const {'': 'Dua-duanya', ...limitSources},
                      onChanged: (v) => draft.setProp('source', v == '' ? null : v),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Labeled(
                    'Bentuk',
                    child: Segments(
                      value: props['style'] ?? '',
                      options: const {'': 'Batang', 'ring': 'Lingkaran'},
                      onChanged: (v) => draft.setProp('style', v == '' ? null : v),
                    ),
                  ),
                ),
              ],
            ),
            Row(
              children: [
                limit('warn', 'Kuning mulai dari (%)', limitWarn),
                const SizedBox(width: 10),
                limit('full', 'Merah mulai dari (%)', limitFull),
              ],
            ),
            Padding(
              padding: const EdgeInsets.only(bottom: 13),
              child: Text(
                'Angkanya diambil tiap 10 menit selama widget ini terlihat. '
                'Ketuk widgetnya untuk mengambil sekarang.',
                style: TextStyle(fontSize: TextSize.small, color: context.colors.muted),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Isi widget mixer: arah jalurnya dan jalur mana yang tampil.
class MixerEditor extends StatelessWidget {
  const MixerEditor({super.key, required this.draft, required this.port});

  final DeckDraft draft;
  final HostPort port;

  static const _groups = {'outs': 'Speaker', 'ins': 'Mic', 'apps': 'Aplikasi'};

  @override
  Widget build(BuildContext context) {
    final Json props = draft.tile!['props'];
    final hidden = {...?(props['hide'] as List?)};
    void show(String id, bool on) {
      final next = [...hidden.where((h) => h != id), if (!on) id];
      draft.setProp('hide', next.isEmpty ? null : next);
    }

    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Caption('Volume mixer'),
          Labeled(
            'Arah jalur',
            child: Segments(
              value: props['dir'] ?? '',
              options: const {'': 'Otomatis', 'up': 'Tegak', 'flat': 'Mendatar'},
              onChanged: (v) => draft.setProp('dir', v == '' ? null : v),
            ),
          ),
          ListenableBuilder(
            listenable: port.feeds,
            builder: (context, _) {
              final channels = channelsOf(port.feeds['mixer']);
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final MapEntry(key: group, value: title) in _groups.entries)
                    if (channels.any((c) => c.group == group)) ...[
                      Padding(
                        padding: const EdgeInsets.only(top: 6, bottom: 3),
                        child: Text(title,
                            style: TextStyle(
                                fontSize: TextSize.small,
                                fontWeight: FontWeight.w600,
                                color: context.colors.muted)),
                      ),
                      for (final channel in channels.where((c) => c.group == group))
                        SizedBox(
                          height: 32,
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  channel.main ? '${channel.fullName} (utama)' : channel.fullName,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              Toggle(
                                label: 'Tampilkan ${channel.fullName}',
                                value: !hidden.contains(channel.id),
                                onChanged: (on) => show(channel.id, on),
                              ),
                            ],
                          ),
                        ),
                    ],
                ],
              );
            },
          ),
          const SizedBox(height: 6),
          Text(
            'Aplikasi muncul sendiri begitu mengeluarkan suara. '
            'Yang disembunyikan tetap tersembunyi walau ditutup lalu dibuka lagi.',
            style: TextStyle(fontSize: TextSize.small, color: context.colors.muted),
          ),
        ],
      ),
    );
  }
}

/// Isi widget Google Calendar: bentuk dan kalender mana yang tampil.
class AgendaEditor extends StatelessWidget {
  const AgendaEditor({super.key, required this.draft, required this.port});

  final DeckDraft draft;
  final HostPort port;

  @override
  Widget build(BuildContext context) {
    final Json props = draft.tile!['props'];
    final hidden = {...?(props['hide'] as List?)};
    final small = TextStyle(fontSize: TextSize.small, color: context.colors.muted);
    void show(String id, bool on) {
      final next = [...hidden.where((h) => h != id), if (!on) id];
      draft.setProp('hide', next.isEmpty ? null : next);
    }

    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Caption('Google Calendar'),
          Labeled(
            'Bentuk',
            child: Segments(
              value: props['style'] ?? '',
              options: const {'': 'Daftar', 'next': 'Berikutnya', 'month': 'Sebulan'},
              onChanged: (v) => draft.setProp('style', v == '' ? null : v),
            ),
          ),
          if (port.info['calendar'] != true)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Row(
                children: [
                  Expanded(child: Text('Google Calendar belum disambungkan.', style: small)),
                  const SizedBox(width: 10),
                  SmallButton(
                    label: 'Sambungkan',
                    icon: Lucide.calendar,
                    onTap: () => openSettings(context, port, SettingsPart.calendar),
                  ),
                ],
              ),
            ),
          ListenableBuilder(
            listenable: port.feeds,
            builder: (context, _) => Column(
              children: [
                for (final Map calendar in port.feeds['agenda']?['calendars'] as List? ?? const [])
                  SizedBox(
                    height: 32,
                    child: Row(
                      children: [
                        Expanded(
                          child: Text('${calendar['name']}', overflow: TextOverflow.ellipsis),
                        ),
                        Toggle(
                          label: 'Tampilkan ${calendar['name']}',
                          value: !hidden.contains(calendar['id']),
                          onChanged: (on) => show(calendar['id'], on),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          Text('Sentuh acaranya di HP untuk melihat rincian dan membuka tautan meeting di PC.',
              style: small),
        ],
      ),
    );
  }
}

/// Isi widget pemutar musik: bentuk dan bagian yang tampil.
class MusicEditor extends StatelessWidget {
  const MusicEditor({super.key, required this.draft});

  final DeckDraft draft;

  @override
  Widget build(BuildContext context) {
    final Json props = draft.tile!['props'];
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Caption('Pemutar musik'),
          Labeled(
            'Bentuk',
            child: Segments(
              value: props['style'] ?? '',
              options: const {
                '': 'Otomatis',
                'side': 'Sampul di kiri',
                'cover': 'Sampul penuh',
                'text': 'Tanpa sampul',
              },
              onChanged: (v) => draft.setProp('style', v == '' ? null : v),
            ),
          ),
          _Option(draft, 'bar', 'Bilah waktu'),
          _Option(draft, 'extra', 'Tombol acak dan ulangi, kalau tempatnya cukup'),
          const SizedBox(height: 6),
          Text(
            'Lagunya diambil dari Windows, jadi Spotify, YouTube di browser, dan pemutar lain '
            'langsung dikenali tanpa login. Kalau ada beberapa yang terbuka, '
            'sentuh nama aplikasinya di HP untuk memilih.',
            style: TextStyle(fontSize: TextSize.small, color: context.colors.muted),
          ),
        ],
      ),
    );
  }
}

/// Isi widget Discord: bagian yang tampil dan loginnya.
class DiscordEditor extends StatelessWidget {
  const DiscordEditor({super.key, required this.draft, required this.port});

  final DeckDraft draft;
  final HostPort port;

  @override
  Widget build(BuildContext context) {
    final small = TextStyle(fontSize: TextSize.small, color: context.colors.muted);
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Caption('Discord'),
          if (port.info['discord'] != true)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Row(
                children: [
                  Expanded(child: Text('Discord belum disambungkan.', style: small)),
                  const SizedBox(width: 10),
                  SmallButton(
                    label: 'Sambungkan',
                    icon: Lucide.headphones,
                    onTap: () => openSettings(context, port, SettingsPart.discord),
                  ),
                ],
              ),
            ),
          _Option(draft, 'people', 'Orang di dalam channel'),
          _Option(draft, 'leave', 'Tombol keluar channel'),
          const SizedBox(height: 6),
          Text('Sentuh nama orang di HP untuk mengatur volumenya. Yang berubah hanya di PC ini.',
              style: small),
        ],
      ),
    );
  }
}

/// Isi widget OBS: bagian mana dari OBS yang tampil.
class StudioEditor extends StatelessWidget {
  const StudioEditor({super.key, required this.draft});

  final DeckDraft draft;

  @override
  Widget build(BuildContext context) {
    final style = draft.tile!['props']['style'];
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Caption('Rekam dan live'),
          Labeled(
            'Isi',
            child: Segments(
              value: style ?? '',
              options: const {'': 'Scene dan tombol', 'items': 'Sumber', 'sounds': 'Suara'},
              onChanged: (v) => draft.setProp('style', v == '' ? null : v),
            ),
          ),
          if (style == null) ...[
            _Option(draft, 'live', 'Tombol live'),
            _Option(draft, 'replay', 'Tombol simpan kejadian barusan'),
          ],
          const SizedBox(height: 6),
          Text(
            'OBS Studio dan Streamlabs dikenali sendiri, mana pun yang terbuka. '
            'Tombol live harus ditahan supaya tidak terpencet tanpa sengaja.',
            style: TextStyle(fontSize: TextSize.small, color: context.colors.muted),
          ),
        ],
      ),
    );
  }
}

/// Isi widget chat: bentuk, ukuran tulisan, dan platform mana yang tampil.
class ChatEditor extends StatelessWidget {
  const ChatEditor({super.key, required this.draft, required this.port});

  final DeckDraft draft;
  final HostPort port;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: port,
        builder: (context, _) {
          final Json props = draft.tile!['props'];
          final hidden = {...?(props['hide'] as List?)};
          final live = (port.info['live'] as Map? ?? const {});
          final ready = {
            if ('${live['twitch']?['channel'] ?? ''}'.isNotEmpty) 'twitch',
            if (live['youtube'] == true) 'youtube',
            if ('${live['kick']?['channel'] ?? ''}'.isNotEmpty) 'kick',
            if (live['rumble'] == true) 'rumble',
          };
          return Panel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Caption('Chat dan penonton'),
                Labeled(
                  'Isi',
                  child: Segments(
                    value: props['style'] ?? '',
                    options: const {'': 'Chat', 'viewers': 'Jumlah penonton'},
                    onChanged: (v) => draft.setProp('style', v == '' ? null : v),
                  ),
                ),
                if (props['style'] == null) ...[
                  Labeled(
                    'Ukuran tulisan',
                    child: Segments(
                      value: props['size'] ?? '',
                      options: const {'small': 'Kecil', '': 'Sedang', 'large': 'Besar'},
                      onChanged: (v) => draft.setProp('size', v == '' ? null : v),
                    ),
                  ),
                  _Option(draft, 'head', 'Penonton dan judul di atas chat'),
                ],
                for (final from in ready)
                  SizedBox(
                    height: 32,
                    child: Row(
                      children: [
                        Expanded(child: Text(livePlatforms[from]!.$1)),
                        Toggle(
                          label: 'Tampilkan ${livePlatforms[from]!.$1}',
                          value: !hidden.contains(from),
                          onChanged: (on) {
                            final next = [...hidden.where((h) => h != from), if (!on) from];
                            draft.setProp('hide', next.isEmpty ? null : next);
                          },
                        ),
                      ],
                    ),
                  ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        ready.isEmpty ? 'Belum ada channel yang diisi.' : 'Tersambung hanya selama widget ini terlihat.',
                        style: TextStyle(fontSize: TextSize.small, color: context.colors.muted),
                      ),
                    ),
                    const SizedBox(width: 10),
                    SmallButton(
                      label: ready.isEmpty ? 'Isi channel' : 'Atur channel',
                      icon: Lucide.radio,
                      onTap: () => openSettings(context, port, SettingsPart.live),
                    ),
                  ],
                ),
              ],
            ),
          );
        },
      );
}

/// Isi hitung mundur dan stopwatch: namanya, lamanya, dan suara saat habis.
class TimerEditor extends StatelessWidget {
  const TimerEditor({super.key, required this.draft, required this.port});

  final DeckDraft draft;
  final HostPort port;

  @override
  Widget build(BuildContext context) {
    final Json props = draft.tile!['props'];
    final up = props['style'] == 'up';
    final seconds = (props['seconds'] as num? ?? usualTimer).round();
    Widget part(String name, int value, int Function(int typed) total) => Expanded(
          child: Labeled(
            name,
            child: TextBox(
              value: '$value',
              onChanged: (text) {
                final typed = int.tryParse(text.trim());
                if (typed == null || typed < 0) return;
                final next = total(typed).clamp(1, 7 * 86400);
                draft.setProps({'seconds': next == usualTimer ? null : next}, merge: 'seconds');
              },
            ),
          ),
        );
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Caption('Hitung mundur dan stopwatch'),
          Labeled(
            'Jenis',
            child: Segments(
              value: up ? 'up' : '',
              options: const {'': 'Hitung mundur', 'up': 'Stopwatch'},
              onChanged: (v) => draft.setProp('style', v == '' ? null : v),
            ),
          ),
          Labeled(
            'Nama',
            child: TextBox(
              value: props['label'] ?? '',
              hint: up ? 'Stopwatch' : 'Mi instan',
              onChanged: (text) =>
                  draft.setProps({'label': text.isEmpty ? null : text}, merge: 'label'),
            ),
          ),
          if (!up) ...[
            Row(
              children: [
                part('Jam', seconds ~/ 3600, (h) => h * 3600 + seconds % 3600),
                const SizedBox(width: 10),
                part('Menit', seconds ~/ 60 % 60,
                    (m) => seconds ~/ 3600 * 3600 + m * 60 + seconds % 60),
                const SizedBox(width: 10),
                part('Detik', seconds % 60, (s) => seconds ~/ 60 * 60 + s),
              ],
            ),
            Labeled(
              'Suara saat habis',
              child: Row(
                children: [
                  Expanded(
                    child: Choice(
                      value: props['sound'] ?? '',
                      options: {
                        '': 'Bunyi bawaan Windows',
                        for (final s in port.sounds) s['file']: s['label'],
                      },
                      onChanged: (file) => draft.setProp('sound', file == '' ? null : file),
                    ),
                  ),
                  const SizedBox(width: 6),
                  OutlinedButton(
                    onPressed: () async {
                      final file = await searchSounds(context, port, picking: true);
                      if (file != null) draft.setProp('sound', file);
                    },
                    child: const Text('Cari'),
                  ),
                ],
              ),
            ),
          ],
          Text(
            up
                ? 'Sentuh untuk mulai dan jeda. Di ukuran satu kotak, tahan untuk mengulang.'
                : 'Sentuh untuk mulai dan jeda. Di ukuran satu kotak, tahan untuk mengulang. '
                    'Yang menghitung PC, jadi tetap berbunyi walau HP terkunci.',
            style: TextStyle(fontSize: TextSize.small, color: context.colors.muted),
          ),
        ],
      ),
    );
  }
}

/// Isi widget daftar tugas: daftar mana yang tampil, dan tugas baru dari PC.
class TodoEditor extends StatefulWidget {
  const TodoEditor({super.key, required this.draft, required this.port});

  final DeckDraft draft;
  final HostPort port;

  @override
  State<TodoEditor> createState() => _TodoEditorState();
}

class _TodoEditorState extends State<TodoEditor> {
  final _new = TextEditingController();

  @override
  void dispose() {
    _new.dispose();
    super.dispose();
  }

  Json get _props => widget.draft.tile!['props'];

  void _add() {
    final text = _new.text.trim();
    if (text.isEmpty) return;
    final list = '${_props['list'] ?? ''}'.trim();
    widget.port.todo(list.isEmpty ? usualList : list, 'add', {'text': text});
    _new.clear();
  }

  @override
  Widget build(BuildContext context) => Panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Caption('Daftar tugas'),
            Labeled(
              'Nama daftar',
              help: 'Widget dengan nama daftar yang sama menampilkan isi yang sama.',
              child: TextBox(
                value: _props['list'] ?? '',
                hint: usualList,
                onChanged: (text) => widget.draft
                    .setProps({'list': text.trim().isEmpty ? null : text}, merge: 'list'),
              ),
            ),
            Labeled(
              'Tugas baru',
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _new,
                      onSubmitted: (_) => _add(),
                      decoration: const InputDecoration(hintText: 'Balas email klien'),
                    ),
                  ),
                  const SizedBox(width: 6),
                  OutlinedButton(onPressed: _add, child: const Text('Tambah')),
                ],
              ),
            ),
          ],
        ),
      );
}

/// Bagian widget yang tampil selama tidak dimatikan.
class _Option extends StatelessWidget {
  const _Option(this.draft, this.name, this.title);

  final DeckDraft draft;
  final String name;
  final String title;

  @override
  Widget build(BuildContext context) => SizedBox(
        height: 32,
        child: Row(
          children: [
            Expanded(child: Text(title, overflow: TextOverflow.ellipsis)),
            Toggle(
              label: title,
              value: draft.tile!['props'][name] != false,
              onChanged: (on) => draft.setProp(name, on ? null : false),
            ),
          ],
        ),
      );
}

/// Isi widget lirik: ukuran tulisan dan izin mencarinya di internet.
class LyricsEditor extends StatelessWidget {
  const LyricsEditor({super.key, required this.draft, required this.port});

  final DeckDraft draft;
  final HostPort port;

  @override
  Widget build(BuildContext context) => Panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Caption('Lirik'),
            Labeled(
              'Ukuran tulisan',
              child: Segments(
                value: draft.tile!['props']['size'] ?? '',
                options: const {'small': 'Kecil', '': 'Sedang', 'large': 'Besar'},
                onChanged: (v) => draft.setProp('size', v == '' ? null : v),
              ),
            ),
            SizedBox(
              height: 32,
              child: Row(
                children: [
                  const Expanded(child: Text('Cari lirik di internet')),
                  ListenableBuilder(
                    listenable: port,
                    builder: (context, _) => Toggle(
                      label: 'Cari lirik di internet',
                      value: port.info['lyrics'] == true,
                      onChanged: (on) => port.send({'t': 'set_lyrics', 'on': on}),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Selama menyala dan widget ini terlihat, judul, artis, dan panjang lagu yang diputar '
              'dikirim ke lrclib.net. Berlaku untuk semua widget lirik. '
              'Sentuh satu baris di HP untuk melompat ke bagian itu.',
              style: TextStyle(fontSize: TextSize.small, color: context.colors.muted),
            ),
          ],
        ),
      );
}

/// Isi widget cuaca: kota dan bentuknya.
class WeatherEditor extends StatelessWidget {
  const WeatherEditor({super.key, required this.draft, required this.port});

  final DeckDraft draft;
  final HostPort port;

  Future<void> _pick(BuildContext context) async {
    final place = await pickPlace(context, port);
    if (place == null) return;
    // Kota pertama sekaligus jadi kota utama, dipakai widget lain dan nilai cuaca di tombol.
    if (port.info['place'] == null) return _makeMain(place);
    draft.setProp('place', place);
  }

  void _makeMain(Json place) {
    port.send({'t': 'set_place', 'place': place});
    draft.setProp('place', null);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: port,
        builder: (context, _) {
          final Json props = draft.tile!['props'];
          final own = props['place'] as Map?;
          final main = port.info['place'] as Map?;
          final small = TextStyle(fontSize: TextSize.small, color: context.colors.muted);
          return Padding(
            padding: const EdgeInsets.only(bottom: 20),
            child: Panel(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Caption('Cuaca'),
                  Labeled(
                    'Kota',
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            '${(own ?? main)?['name'] ?? 'Belum dipilih'}',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        SmallButton(
                          label: own == null && main == null ? 'Pilih kota' : 'Ganti kota',
                          icon: Lucide.mapPin,
                          onTap: () => _pick(context),
                        ),
                      ],
                    ),
                  ),
                  if (own != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Row(
                        children: [
                          SmallButton(
                            label: 'Jadikan kota utama',
                            onTap: () => _makeMain(own.cast()),
                          ),
                          const SizedBox(width: 6),
                          if (main != null)
                            SmallButton(
                              label: 'Ikuti kota utama (${main['name']})',
                              onTap: () => draft.setProp('place', null),
                            ),
                        ],
                      ),
                    ),
                  Labeled(
                    'Isi',
                    child: Segments(
                      value: props['style'] ?? '',
                      options: const {
                        '': 'Lengkap',
                        'now': 'Sekarang',
                        'hours': 'Per jam',
                        'days': 'Per hari',
                      },
                      onChanged: (v) => draft.setProp('style', v == '' ? null : v),
                    ),
                  ),
                  Text(
                    'Diambil dari Open-Meteo tiap 15 menit selama terlihat. '
                    'Yang dikirim ke sana hanya letak kotanya.',
                    style: small,
                  ),
                ],
              ),
            ),
          );
        },
      );
}

/// Jendela pencarian suara. Mengembalikan nama untuk aksi putar suara kalau [picking].
Future<String?> searchSounds(BuildContext context, HostPort port, {bool picking = false}) =>
    openSheet<String>(
      context,
      (context) => Sheet(
        title: 'Cari suara di PC',
        width: 640,
        height: 560,
        child: SoundFinder(
          link: port,
          playing: (port.live, () => port.live.playing),
          keepLabel: picking ? 'Pakai' : 'Tambah',
          onKept: picking ? (file, _) => Navigator.pop(context, file) : null,
        ),
      ),
    );
