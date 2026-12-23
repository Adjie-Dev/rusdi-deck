import 'package:flutter/material.dart';

import '../lucide.dart';
import '../theme.dart';
import '../tiles/tile_face.dart';
import 'draft.dart';

/// Satu isian pada sebuah aksi.
class Arg {
  const Arg(this.key, this.label, this.type,
      {this.hint, this.options = const {}, this.start, this.list, this.of, this.when});

  final String key;
  final String label;
  final ArgType type;
  final String? hint;
  final Map<String, String> options;
  final Object? start;

  /// Daftar dari OBS yang bisa dipilih, dan isian lain yang menentukan isinya.
  final String? list;
  final String? of;

  /// Hanya tampil kalau isian lain bernilai salah satu dari ini.
  final (String, Set<Object?>)? when;

  bool shown(Json args) => switch (when) {
        (final key, final values) => values.contains(args[key]),
        null => true,
      };
}

enum ArgType {
  text, long, number, choice, target, hotkey, sound, folder, variable, channel, device, script, voice, studio, //
  steps, cases, program, programs, targets, project, others, point,
}

/// Kelompok aksi di jendela pemilih, sekaligus warna garis kartunya.
enum ActionGroup {
  open('Aplikasi dan situs', Lucide.appWindow, Color(0xFF3B82F6)),
  sound('Suara dan musik', Lucide.megaphone, Color(0xFF22C55E)),
  discord('Discord', Lucide.headphones, Color(0xFF5865F2)),
  studio('Rekam dan live', Lucide.radio, Color(0xFFDB2777)),
  keyboard('Keyboard dan mouse', Lucide.keyboard, Color(0xFF6366F1)),
  deck('Deck', Lucide.layoutGrid, Color(0xFF2196F3)),
  system('PC', Lucide.monitor, Color(0xFFEF4444)),
  web('Internet', Lucide.globe, Color(0xFF0EA5E9)),
  flow('Alur', Lucide.split, Color(0xFFF59E0B)),
  variable('Variabel', Lucide.braces, Color(0xFF8B5CF6));

  const ActionGroup(this.title, this.icon, this.color);

  final String title;
  final IconData icon;
  final Color color;
}

class ActionInfo {
  const ActionInfo(
    this.name,
    this.icon,
    this.group,
    this.about, {
    this.args = const [],
    this.start = const {},
  });

  final String name;
  final IconData icon;
  final ActionGroup group;
  final String about;
  final List<Arg> args;
  final Map<String, Object?> start;
}

const windowChoices = {
  'focus': 'Bawa ke depan',
  'left': 'Setengah layar kiri',
  'right': 'Setengah layar kanan',
  'center': 'Ke tengah',
  'next': 'Pindah ke monitor lain',
  'maximize': 'Penuhi layar',
  'minimize': 'Kecilkan',
  'restore': 'Kembalikan ukuran',
  'top': 'Selalu di atas, nyala atau mati',
  'close': 'Tutup',
};

const comparisons = {
  'equal': 'sama dengan',
  'different': 'berbeda dari',
  'above': 'di atas',
  'below': 'di bawah',
  'contains': 'berisi',
};

const powerChoices = {
  'lock': 'Kunci layar',
  'sleep': 'Tidurkan',
  'hibernate': 'Hibernasi',
  'logoff': 'Keluar akun',
  'restart': 'Mulai ulang',
  'shutdown': 'Matikan',
};

/// Untuk aksi yang menyalakan dan mematikan sesuatu.
const _switch = {'toggle': 'Ganti keadaan', 'on': 'Nyalakan', 'off': 'Matikan'};

/// Semua aksi yang dikenal PC. Kuncinya sama dengan nama aksi di host.
const actionCatalog = <String, ActionInfo>{
  'open': ActionInfo('Buka aplikasi, berkas, atau situs', Lucide.externalLink, ActionGroup.open,
      'Membuka aplikasi, berkas, folder, atau alamat situs.', args: [
    Arg('target', 'Yang dibuka', ArgType.target, hint: 'Alamat situs atau lokasi berkas'),
    Arg('args', 'Parameter tambahan', ArgType.text, hint: 'Boleh kosong'),
  ]),
  'apps': ActionInfo('Ganti kumpulan program', Lucide.briefcase, ActionGroup.open,
      'Membuka beberapa program sekaligus, dan menutup yang tidak dipakai.', args: [
    Arg('open', 'Yang dibuka', ArgType.targets),
    Arg('others', 'Yang ditutup', ArgType.others),
    Arg('close', 'Program yang ditutup', ArgType.programs, when: ('others', {null, false})),
    Arg('keep', 'Jangan ditutup', ArgType.programs, when: ('others', {true})),
  ]),
  'window': ActionInfo('Atur jendela', Lucide.appWindow, ActionGroup.open,
      'Memindah, mengecilkan, atau menutup jendela.', start: {'do': 'left'}, args: [
    Arg('do', 'Perintah', ArgType.choice, options: windowChoices),
    Arg('app', 'Jendela', ArgType.program, hint: 'Kosong: yang sedang dipakai'),
  ]),
  'vscode': ActionInfo('Buka folder di VS Code', Lucide.codeXml, ActionGroup.open,
      'Membuka satu folder langsung di VS Code.', args: [
    Arg('folder', 'Folder', ArgType.project, hint: r'D:\proyek\toko'),
  ]),
  'command': ActionInfo('Jalankan perintah', Lucide.terminal, ActionGroup.open,
      'Menjalankan perintah cmd tanpa jendela.', args: [
    Arg('line', 'Perintah cmd', ArgType.long, hint: 'ipconfig /flushdns'),
  ]),
  'sound': ActionInfo('Putar suara', Lucide.megaphone, ActionGroup.sound,
      'Memutar satu suara dari Soundboard di speaker PC.', args: [
    Arg('file', 'Suara', ArgType.sound),
  ]),
  'stop_sounds': ActionInfo('Hentikan semua suara', Lucide.circleStop, ActionGroup.sound,
      'Mematikan semua suara Soundboard yang sedang berbunyi.'),
  'media': ActionInfo('Kontrol musik', Lucide.music, ActionGroup.sound,
      'Putar, jeda, atau ganti lagu di Spotify, YouTube, dan pemutar lain.',
      start: {'do': 'play'}, args: [
    Arg('do', 'Perintah', ArgType.choice, options: {
      'play': 'Putar atau jeda',
      'next': 'Lagu berikutnya',
      'previous': 'Lagu sebelumnya',
      'stop': 'Berhenti',
      'forward': 'Maju 10 detik',
      'back': 'Mundur 10 detik',
      'shuffle': 'Acak nyala atau mati',
      'repeat': 'Ganti cara mengulang',
    }),
  ]),
  'volume': ActionInfo('Volume PC', Lucide.volume2, ActionGroup.sound,
      'Menaikkan, menurunkan, mengatur, atau membisukan suara PC.', start: {'change': 5}),
  'mix': ActionInfo('Volume aplikasi atau perangkat', Lucide.slidersVertical, ActionGroup.sound,
      'Mengatur atau membisukan satu aplikasi, speaker, atau mic saja.',
      start: {'target': 'in', 'mute': 'toggle'}, args: [
    Arg('target', 'Yang diatur', ArgType.channel),
  ]),
  'device': ActionInfo('Ganti speaker atau mic', Lucide.speaker, ActionGroup.sound,
      'Memindah suara PC ke speaker lain, atau memakai mic lain.', args: [
    Arg('id', 'Pindah ke', ArgType.device),
  ]),
  'to_mic': ActionInfo('Suara ke mic', Lucide.mic, ActionGroup.sound,
      'Soundboard ikut terdengar di mic Discord atau game.', start: {'to': 'toggle'}, args: [
    Arg('to', 'Jadikan', ArgType.choice, options: _switch),
  ]),
  'discord_mute': ActionInfo('Bisukan mic Discord', Lucide.micOff, ActionGroup.discord,
      'Mematikan atau menyalakan mic di Discord saja.', start: {'to': 'toggle'}, args: [
    Arg('to', 'Jadikan', ArgType.choice,
        options: {'toggle': 'Ganti keadaan', 'on': 'Bisu', 'off': 'Tidak bisu'}),
  ]),
  'discord_deafen': ActionInfo('Matikan suara Discord', Lucide.headphoneOff, ActionGroup.discord,
      'Tidak mendengar siapa pun, dan mic ikut mati.', start: {'to': 'toggle'}, args: [
    Arg('to', 'Jadikan', ArgType.choice,
        options: {'toggle': 'Ganti keadaan', 'on': 'Suara mati', 'off': 'Suara nyala'}),
  ]),
  'discord_join': ActionInfo('Masuk voice channel', Lucide.logIn, ActionGroup.discord,
      'Masuk atau pindah ke satu voice channel.', args: [
    Arg('channel', 'Channel', ArgType.voice),
  ]),
  'discord_leave': ActionInfo('Keluar voice channel', Lucide.phoneOff, ActionGroup.discord,
      'Meninggalkan voice channel yang sedang diikuti.'),
  'obs_record': ActionInfo('Rekam', Lucide.circleDot, ActionGroup.studio,
      'Mulai atau berhenti merekam di OBS atau Streamlabs.', start: {'to': 'toggle'}, args: [
    Arg('to', 'Jadikan', ArgType.choice, options: _switch),
  ]),
  'obs_pause': ActionInfo('Jeda rekaman', Lucide.pause, ActionGroup.studio,
      'Menjeda atau melanjutkan rekaman OBS.', start: {'to': 'toggle'}, args: [
    Arg('to', 'Jadikan', ArgType.choice,
        options: {'toggle': 'Ganti keadaan', 'on': 'Jeda', 'off': 'Lanjutkan'}),
  ]),
  'obs_live': ActionInfo('Live', Lucide.radio, ActionGroup.studio,
      'Mulai atau mengakhiri siaran.', start: {'to': 'toggle'}, args: [
    Arg('to', 'Jadikan', ArgType.choice, options: _switch),
  ]),
  'obs_scene': ActionInfo('Ganti scene', Lucide.clapperboard, ActionGroup.studio,
      'Menampilkan scene lain.', args: [
    Arg('name', 'Scene', ArgType.studio, list: 'scenes', hint: 'Nama scene'),
  ]),
  'obs_item': ActionInfo('Tampilkan sumber', Lucide.eye, ActionGroup.studio,
      'Memunculkan atau menyembunyikan sumber, misalnya webcam.', start: {'to': 'toggle'}, args: [
    Arg('name', 'Sumber', ArgType.studio, list: 'items', of: 'scene', hint: 'Nama sumber'),
    Arg('scene', 'Di scene', ArgType.studio, list: 'scenes', hint: 'Kosong: yang sedang tampil'),
    Arg('to', 'Jadikan', ArgType.choice,
        options: {'toggle': 'Ganti keadaan', 'on': 'Tampil', 'off': 'Sembunyi'}),
  ]),
  'obs_mute': ActionInfo('Bisukan suara OBS', Lucide.volumeX, ActionGroup.studio,
      'Membisukan satu sumber suara di rekaman dan siaran saja.', start: {'to': 'toggle'}, args: [
    Arg('name', 'Sumber suara', ArgType.studio, list: 'sounds', hint: 'Nama sumber'),
    Arg('to', 'Jadikan', ArgType.choice,
        options: {'toggle': 'Ganti keadaan', 'on': 'Bisu', 'off': 'Tidak bisu'}),
  ]),
  'obs_volume': ActionInfo('Volume suara OBS', Lucide.slidersVertical, ActionGroup.studio,
      'Mengatur keras satu sumber suara.', start: {'set': 80}, args: [
    Arg('name', 'Sumber suara', ArgType.studio, list: 'sounds', hint: 'Nama sumber'),
    Arg('set', 'Keras suara (0 sampai 100)', ArgType.number),
  ]),
  'obs_save_replay': ActionInfo('Simpan kejadian barusan', Lucide.save, ActionGroup.studio,
      'Menyimpan isi replay buffer jadi video.'),
  'obs_replay': ActionInfo('Replay buffer', Lucide.rotateCcw, ActionGroup.studio,
      'Menyalakan atau mematikan replay buffer.', start: {'to': 'toggle'}, args: [
    Arg('to', 'Jadikan', ArgType.choice, options: _switch),
  ]),
  'obs_chapter': ActionInfo('Tandai rekaman', Lucide.flag, ActionGroup.studio,
      'Memberi tanda bab di rekaman OBS. Hanya untuk format Hybrid MP4.'),
  'obs_camera': ActionInfo('Kamera virtual', Lucide.camera, ActionGroup.studio,
      'Tampilan OBS dipakai sebagai kamera di aplikasi lain.', start: {'to': 'toggle'}, args: [
    Arg('to', 'Jadikan', ArgType.choice, options: _switch),
  ]),
  'obs_filter': ActionInfo('Filter sumber', Lucide.slidersHorizontal, ActionGroup.studio,
      'Menyalakan atau mematikan satu filter di OBS.', start: {'to': 'toggle'}, args: [
    Arg('source', 'Sumber', ArgType.studio, list: 'sources', hint: 'Nama sumber atau scene'),
    Arg('name', 'Filter', ArgType.studio, list: 'filters', of: 'source', hint: 'Nama filter'),
    Arg('to', 'Jadikan', ArgType.choice, options: _switch),
  ]),
  'obs_text': ActionInfo('Ganti tulisan di OBS', Lucide.type, ActionGroup.studio,
      'Mengisi sumber teks, misalnya skor atau pesan.', args: [
    Arg('name', 'Sumber teks', ArgType.studio, list: 'sources', hint: 'Nama sumber'),
    Arg('text', 'Tulisan', ArgType.long),
  ]),
  'obs_media': ActionInfo('Kontrol media di OBS', Lucide.play, ActionGroup.studio,
      'Memutar atau menghentikan video dan suara di OBS.', start: {'what': 'restart'}, args: [
    Arg('name', 'Sumber media', ArgType.studio, list: 'sources', hint: 'Nama sumber'),
    Arg('what', 'Perintah', ArgType.choice, options: {
      'restart': 'Putar dari awal',
      'play': 'Putar',
      'pause': 'Jeda',
      'stop': 'Berhenti',
    }),
  ]),
  'obs_reload': ActionInfo('Muat ulang browser OBS', Lucide.rotateCw, ActionGroup.studio,
      'Menyegarkan sumber browser, misalnya alert.', args: [
    Arg('name', 'Sumber browser', ArgType.studio, list: 'sources', hint: 'Nama sumber'),
  ]),
  'obs_screenshot': ActionInfo('Potret scene', Lucide.image, ActionGroup.studio,
      'Menyimpan gambar scene yang sedang tampil.', start: {'folder': ''}, args: [
    Arg('folder', 'Simpan di folder', ArgType.text, hint: 'Kosong: folder rekaman OBS'),
  ]),
  'obs_collection': ActionInfo('Ganti kumpulan scene', Lucide.layers, ActionGroup.studio,
      'Memakai scene collection lain di OBS.', args: [
    Arg('name', 'Kumpulan', ArgType.studio, list: 'collections', hint: 'Nama kumpulan'),
  ]),
  'obs_profile': ActionInfo('Ganti profil OBS', Lucide.settings, ActionGroup.studio,
      'Memakai setelan rekaman dan siaran lain.', args: [
    Arg('name', 'Profil', ArgType.studio, list: 'profiles', hint: 'Nama profil'),
  ]),
  'obs_studio_mode': ActionInfo('Mode studio', Lucide.split, ActionGroup.studio,
      'Menampilkan pratinjau sebelum scene disiarkan.', start: {'to': 'toggle'}, args: [
    Arg('to', 'Jadikan', ArgType.choice, options: _switch),
  ]),
  'obs_cut': ActionInfo('Siarkan pratinjau', Lucide.expand, ActionGroup.studio,
      'Memindah pratinjau di mode studio ke siaran.'),
  'obs_raw': ActionInfo('Permintaan OBS lain', Lucide.terminal, ActionGroup.studio,
      'Untuk perintah OBS WebSocket yang belum ada di daftar ini.', start: {'data': '{}'}, args: [
    Arg('request', 'Nama permintaan', ArgType.text, hint: 'SetCurrentSceneTransition'),
    Arg('data', 'Isi (JSON)', ArgType.long, hint: '{"transitionName": "Fade"}'),
  ]),
  'twitch_say': ActionInfo('Kirim chat Twitch', Lucide.send, ActionGroup.studio,
      'Mengirim pesan ke chat channel sendiri.', args: [
    Arg('text', 'Pesan', ArgType.long, hint: 'Paling panjang 500 huruf'),
  ]),
  'twitch_clip': ActionInfo('Buat clip Twitch', Lucide.scissors, ActionGroup.studio,
      'Menyimpan kejadian barusan jadi clip.'),
  'twitch_marker': ActionInfo('Tandai siaran Twitch', Lucide.flag, ActionGroup.studio,
      'Memberi tanda supaya mudah dicari di rekaman siaran.', args: [
    Arg('text', 'Catatan', ArgType.text, hint: 'Boleh kosong'),
  ]),
  'twitch_title': ActionInfo('Ganti judul Twitch', Lucide.pencil, ActionGroup.studio,
      'Mengubah judul siaran.', args: [
    Arg('text', 'Judul', ArgType.text),
  ]),
  'twitch_mode': ActionInfo('Mode chat Twitch', Lucide.shield, ActionGroup.studio,
      'Membatasi siapa yang boleh menulis di chat.', start: {'which': 'slow', 'to': 'on'}, args: [
    Arg('which', 'Mode', ArgType.choice, options: {
      'slow': 'Lambat',
      'followers': 'Hanya pengikut',
      'members': 'Hanya pelanggan',
      'emotes': 'Hanya emote',
    }),
    Arg('to', 'Jadikan', ArgType.choice, options: {'on': 'Nyalakan', 'off': 'Matikan'}),
  ]),
  'twitch_clear': ActionInfo('Bersihkan chat Twitch', Lucide.trash2, ActionGroup.studio,
      'Menghapus semua pesan di chat.'),
  'twitch_ad': ActionInfo('Putar iklan Twitch', Lucide.megaphone, ActionGroup.studio,
      'Hanya untuk channel Affiliate atau Partner.', start: {'set': 60}, args: [
    Arg('set', 'Lama (30 sampai 180 detik)', ArgType.number),
  ]),
  'join': ActionInfo('Gabung meeting', Lucide.video, ActionGroup.open,
      'Membuka tautan meeting terdekat dari Google Calendar di PC.'),
  'hotkey': ActionInfo('Tekan tombol keyboard', Lucide.keyboard, ActionGroup.keyboard,
      'Menekan kombinasi tombol, misalnya Ctrl+Shift+M.', args: [
    Arg('keys', 'Kombinasi', ArgType.hotkey, hint: 'ctrl+shift+m'),
  ]),
  'text': ActionInfo('Ketik teks', Lucide.type, ActionGroup.keyboard,
      'Mengetikkan tulisan di jendela yang sedang aktif.', args: [
    Arg('text', 'Teks', ArgType.long, hint: 'Diketik di jendela yang sedang aktif'),
  ]),
  'clipboard': ActionInfo('Salin atau tempel teks', Lucide.clipboard, ActionGroup.keyboard,
      'Mengisi clipboard dengan tulisan tetap. Isi clipboard sebelumnya terganti.',
      start: {'do': 'paste'}, args: [
    Arg('text', 'Teks', ArgType.long, hint: 'Alamat, nomor rekening, atau balasan'),
    Arg('do', 'Setelah disalin', ArgType.choice,
        options: {'paste': 'Langsung tempel', 'copy': 'Cukup salin'}),
  ]),
  'mouse': ActionInfo('Mouse', Lucide.mouse, ActionGroup.keyboard,
      'Mengklik, menggulir, atau memindah mouse.', start: {'do': 'left'}, args: [
    Arg('do', 'Perintah', ArgType.choice, options: {
      'left': 'Klik kiri',
      'double': 'Klik dua kali',
      'right': 'Klik kanan',
      'middle': 'Klik tengah',
      'scroll': 'Gulir',
      'move': 'Pindah ke titik di layar',
      'by': 'Geser dari letak sekarang',
    }),
    Arg('x', 'Letak', ArgType.point, when: ('do', {'move'})),
    Arg('x', 'Ke kanan (piksel, boleh minus)', ArgType.number, when: ('do', {'by'})),
    Arg('y', 'Ke bawah (piksel, boleh minus)', ArgType.number, when: ('do', {'by'})),
    Arg('y', 'Ke bawah (kali, minus untuk ke atas)', ArgType.number, when: ('do', {'scroll'})),
  ]),
  'go': ActionInfo('Pindah folder atau profil', Lucide.folder, ActionGroup.deck,
      'Membuka folder lain di HP.', args: [
    Arg('folder', 'Tujuan', ArgType.folder),
  ]),
  'phone': ActionInfo('Atur HP', Lucide.smartphone, ActionGroup.deck,
      'Meredupkan, menggetarkan, atau memutar layar HP.',
      start: {'do': 'rest', 'percent': 60, 'pattern': 'once', 'turn': 'auto'}, args: [
    Arg('do', 'Perintah', ArgType.choice, options: {
      'rest': 'Redupkan layar sekarang',
      'wake': 'Bangunkan layar',
      'brightness': 'Atur kecerahan',
      'vibrate': 'Getarkan',
      'rotation': 'Putar layar',
    }),
    Arg('percent', 'Kecerahan (%), kosong untuk mengikuti HP', ArgType.number,
        when: ('do', {'brightness'})),
    Arg('pattern', 'Getaran', ArgType.choice,
        options: {'once': 'Sekali', 'twice': 'Dua kali', 'long': 'Panjang'},
        when: ('do', {'vibrate'})),
    Arg('turn', 'Arah layar', ArgType.choice,
        options: {'auto': 'Ikuti HP', 'landscape': 'Mendatar', 'portrait': 'Tegak'},
        when: ('do', {'rotation'})),
  ]),
  'power': ActionInfo('Kunci atau matikan PC', Lucide.power, ActionGroup.system,
      'Mengunci, menidurkan, memulai ulang, atau mematikan PC.',
      start: {'do': 'lock'},
      args: [Arg('do', 'Perintah', ArgType.choice, options: powerChoices)]),
  'brightness': ActionInfo('Kecerahan monitor', Lucide.sunDim, ActionGroup.system,
      'Untuk monitor luar yang mendukung DDC/CI. Semua monitor ikut berubah.', start: {'set': 50}),
  'http': ActionInfo('Permintaan HTTP', Lucide.globe, ActionGroup.web,
      'Memanggil alamat di internet atau jaringan rumah, dan menyimpan jawabannya.',
      start: {'method': 'GET'}, args: [
    Arg('url', 'Alamat', ArgType.text, hint: 'http://192.168.1.20/lampu?nyala=1'),
    Arg('method', 'Cara', ArgType.choice,
        options: {'GET': 'GET', 'POST': 'POST', 'PUT': 'PUT', 'PATCH': 'PATCH', 'DELETE': 'DELETE'}),
    Arg('headers', 'Header', ArgType.long, hint: 'Satu per baris, misalnya Authorization: Bearer …'),
    Arg('body', 'Isi', ArgType.long,
        hint: '{"nyala": true}', when: ('method', {'POST', 'PUT', 'PATCH', 'DELETE'})),
    Arg('var', 'Simpan jawaban ke', ArgType.variable, hint: 'Boleh kosong'),
    Arg('path', 'Bagian JSON yang disimpan', ArgType.text, hint: 'data.0.suhu, kosong untuk semua'),
  ]),
  'websocket': ActionInfo('Pesan WebSocket', Lucide.plug, ActionGroup.web,
      'Mengirim satu pesan, lalu menunggu jawabannya kalau mau disimpan.', args: [
    Arg('url', 'Alamat', ArgType.text, hint: 'ws://192.168.1.20:8080'),
    Arg('text', 'Pesan', ArgType.long),
    Arg('var', 'Simpan jawaban ke', ArgType.variable, hint: 'Boleh kosong'),
    Arg('path', 'Bagian JSON yang disimpan', ArgType.text, hint: 'data.suhu, kosong untuk semua'),
  ]),
  'webhook': ActionInfo('Webhook Discord atau Slack', Lucide.webhook, ActionGroup.web,
      'Mengirim pesan ke channel lewat alamat webhook-nya.', args: [
    Arg('text', 'Pesan', ArgType.long),
    Arg('url', 'Alamat webhook', ArgType.text, hint: 'https://discord.com/api/webhooks/…'),
  ]),
  'wait': ActionInfo('Tunggu', Lucide.timer, ActionGroup.flow,
      'Memberi jeda sebelum aksi berikutnya.', start: {'ms': 500}, args: [
    Arg('ms', 'Milidetik (1000 = 1 detik)', ArgType.number),
  ]),
  'if': ActionInfo('Kalau… maka…', Lucide.split, ActionGroup.flow,
      'Menjalankan aksi berbeda tergantung sebuah nilai.', start: {
    'is': 'equal'
  }, args: [
    Arg('var', 'Nilai yang dicek', ArgType.variable, hint: 'mode'),
    Arg('is', 'Perbandingan', ArgType.choice, options: comparisons),
    Arg('value', 'Pembanding', ArgType.text, hint: 'kerja'),
    Arg('then', 'Maka', ArgType.steps),
    Arg('else', 'Kalau tidak', ArgType.steps),
  ]),
  'switch': ActionInfo('Pilih menurut nilai', Lucide.listTree, ActionGroup.flow,
      'Menjalankan aksi yang berbeda untuk tiap isi sebuah nilai.', args: [
    Arg('var', 'Nilai yang dicek', ArgType.variable, hint: 'mode'),
    Arg('cases', 'Pilihan', ArgType.cases),
    Arg('else', 'Kalau tidak ada yang cocok', ArgType.steps),
  ]),
  'repeat': ActionInfo('Ulangi', Lucide.repeat, ActionGroup.flow,
      'Menjalankan aksi yang sama beberapa kali.', start: {'times': 3}, args: [
    Arg('times', 'Berapa kali (paling banyak 1000)', ArgType.number),
    Arg('steps', 'Yang diulang', ArgType.steps),
  ]),
  'while': ActionInfo('Ulangi selama…', Lucide.rotateCw, ActionGroup.flow,
      'Mengulang terus selama syaratnya terpenuhi, paling lama 10 menit.', start: {
    'is': 'equal'
  }, args: [
    Arg('var', 'Nilai yang dicek', ArgType.variable, hint: 'mode'),
    Arg('is', 'Perbandingan', ArgType.choice, options: comparisons),
    Arg('value', 'Pembanding', ArgType.text, hint: 'kerja'),
    Arg('steps', 'Yang diulang', ArgType.steps),
  ]),
  'script': ActionInfo('Jalankan script', Lucide.scroll, ActionGroup.flow,
      'Menjalankan rangkaian aksi yang dibuat di halaman Otomatis.', args: [
    Arg('id', 'Script', ArgType.script),
  ]),
  'set': ActionInfo('Simpan nilai', Lucide.save, ActionGroup.variable,
      'Mengisi sebuah variabel, misalnya mode jadi kerja.', args: [
    Arg('var', 'Nama', ArgType.variable, hint: 'mode'),
    Arg('value', 'Nilai', ArgType.text, hint: 'kerja'),
  ]),
  'add': ActionInfo('Tambah angka', Lucide.circlePlus, ActionGroup.variable,
      'Menambah atau mengurangi angka di sebuah variabel.', start: {'by': 1}, args: [
    Arg('var', 'Nama', ArgType.variable, hint: 'skor'),
    Arg('by', 'Ditambah berapa (boleh minus)', ArgType.number),
  ]),
};

const triggerNames = {
  'tap': 'Ketuk',
  'down': 'Sentuh',
  'hold': 'Tahan',
  'double': '2x ketuk',
};

const triggerHelp = {
  'tap': 'Jalan saat jari diangkat.',
  'down': 'Jalan seketika saat jari menyentuh. Paling cepat, cocok untuk suara.',
  'hold': 'Jalan setelah ditahan setengah detik.',
  'double': 'Jalan setelah diketuk dua kali. Ketuk biasa jadi menunggu sebentar.',
};

/// Nilai yang selalu disediakan PC.
const builtInVars = {
  'cpu': 'Pemakaian CPU (%)',
  'ram': 'Pemakaian RAM (%)',
  'gpu': 'Pemakaian GPU (%)',
  'cpu_suhu': 'Suhu CPU (°C)',
  'gpu_suhu': 'Suhu GPU (°C)',
  'gpu_terpanas': 'Titik terpanas GPU (°C)',
  'gpu_kipas': 'Putaran kipas GPU (rpm)',
  'gpu_watt': 'Daya GPU (watt)',
  'volume': 'Volume PC (%)',
  'bisu': 'PC sedang bisu',
  'aplikasi': 'Aplikasi yang sedang dipakai',
  'kecerahan': 'Kecerahan monitor (%)',
  'waktu_habis': 'Hitung mundur yang terakhir habis',
  'tugas_sisa': 'Jumlah tugas yang belum selesai',
  'hp_baterai': 'Baterai HP (%)',
  'hp_mengisi': 'HP sedang diisi dayanya',
  'mic': 'Volume mic (%)',
  'mic_bisu': 'Mic sedang bisu',
  'suara_ke_mic': 'Soundboard sedang dikirim ke mic',
  'discord_bisu': 'Mic Discord sedang bisu',
  'discord_tuli': 'Suara Discord sedang dimatikan',
  'discord_channel': 'Voice channel yang sedang diikuti',
  'discord_orang': 'Jumlah orang di voice channel',
  'discord_bicara': 'Yang sedang bicara di Discord',
  'obs_scene': 'Scene OBS yang sedang tampil',
  'obs_rekam': 'OBS sedang merekam',
  'obs_jeda': 'Rekaman OBS sedang dijeda',
  'obs_live': 'OBS sedang live',
  'obs_replay': 'Replay buffer sedang menyala',
  'obs_kamera': 'Kamera virtual sedang menyala',
  'obs_rekam_waktu': 'Lama rekaman',
  'obs_live_waktu': 'Lama siaran',
  'obs_fps': 'FPS OBS',
  'live_penonton': 'Jumlah penonton semua platform',
  'live_penonton_twitch': 'Penonton Twitch',
  'live_penonton_youtube': 'Penonton YouTube',
  'live_penonton_kick': 'Penonton Kick',
  'live_penonton_rumble': 'Penonton Rumble',
  'live_pengikut': 'Jumlah pengikut',
  'live_pengikut_baru': 'Pengikut terbaru',
  'live_judul': 'Judul siaran',
  'live_chat': 'Chat terakhir',
  'claude_5jam': 'Limit Claude 5 jam (%)',
  'claude_mingguan': 'Limit Claude mingguan (%)',
  'claude_reset': 'Sisa waktu sampai limit Claude 5 jam direset',
  'claude_reset_mingguan': 'Sisa waktu sampai limit Claude mingguan direset',
  'codex_5jam': 'Limit Codex 5 jam (%)',
  'codex_mingguan': 'Limit Codex mingguan (%)',
  'codex_reset': 'Sisa waktu sampai limit Codex 5 jam direset',
  'codex_reset_mingguan': 'Sisa waktu sampai limit Codex mingguan direset',
  'acara_nama': 'Judul acara Google Calendar berikutnya',
  'acara_lagi': 'Sisa waktu sampai acara berikutnya',
  'lagu_judul': 'Judul lagu yang diputar',
  'lagu_artis': 'Artis lagu yang diputar',
  'lagu_main': 'Lagu sedang diputar',
  'cuaca_suhu': 'Suhu sekarang (°C)',
  'cuaca_terasa': 'Suhu yang terasa (°C)',
  'cuaca_langit': 'Keadaan cuaca, misalnya Hujan ringan',
  'cuaca_hujan': 'Kemungkinan hujan 3 jam ke depan (%)',
};

/// Isinya bukan angka, jadi tidak ditawarkan untuk meter dan grafik.
const wordVars = {
  'hp_mengisi',
  'waktu_habis',
  'bisu',
  'aplikasi',
  'mic_bisu',
  'suara_ke_mic',
  'discord_bisu',
  'discord_tuli',
  'discord_channel',
  'discord_bicara',
  'obs_scene',
  'obs_rekam',
  'obs_jeda',
  'obs_live',
  'obs_replay',
  'obs_kamera',
  'obs_rekam_waktu',
  'obs_live_waktu',
  'live_pengikut_baru',
  'live_judul',
  'live_chat',
  'claude_reset',
  'claude_reset_mingguan',
  'codex_reset',
  'codex_reset_mingguan',
  'acara_nama',
  'acara_lagi',
  'lagu_judul',
  'lagu_artis',
  'lagu_main',
  'cuaca_langit',
};

/// Yang hanya bisa dibaca, jadi tidak bisa diatur lewat slider.
const readOnlyVars = {
  'hp_baterai',
  'tugas_sisa',
  'cpu',
  'ram',
  'gpu',
  'cpu_suhu',
  'gpu_suhu',
  'gpu_terpanas',
  'gpu_kipas',
  'gpu_watt',
  'discord_orang',
  'obs_fps',
  'live_penonton',
  'live_penonton_twitch',
  'live_penonton_youtube',
  'live_penonton_kick',
  'live_penonton_rumble',
  'live_pengikut',
  'claude_5jam',
  'claude_mingguan',
  'codex_5jam',
  'codex_mingguan',
  'cuaca_suhu',
  'cuaca_terasa',
  'cuaca_hujan',
  ...wordVars,
};

const kindNames = {
  'button': 'Tombol',
  'slider': 'Slider',
  'gauge': 'Meter',
  'chart': 'Grafik',
  'clock': 'Jam',
  'limits': 'Limit AI',
  'mixer': 'Volume mixer',
  'agenda': 'Google Calendar',
  'music': 'Pemutar musik',
  'lyrics': 'Lirik',
  'weather': 'Cuaca',
  'discord': 'Discord',
  'studio': 'Rekam dan live',
  'chat': 'Chat dan penonton',
  'timer': 'Hitung mundur dan stopwatch',
  'todo': 'Daftar tugas',
};

/// Contoh nilai untuk pratinjau di editor.
const sampleVars = <String, dynamic>{
  'cpu': 37,
  'ram': 62,
  'gpu': 18,
  'cpu_suhu': 58,
  'gpu_suhu': 64,
  'gpu_terpanas': 79,
  'gpu_kipas': 1240,
  'gpu_watt': 96,
  'volume': 45,
  'kecerahan': 70,
  'hp_baterai': 82,
  'hp_mengisi': false,
  'bisu': false,
  'aplikasi': 'Code',
  'mic': 80,
  'mic_bisu': false,
  'claude_5jam': 31,
  'claude_mingguan': 58,
};

Json newStep(String action) =>
    {'action': action, 'args': <String, dynamic>{...?actionCatalog[action]?.start}};

class Preset {
  const Preset(
    this.name,
    this.about,
    this.tile, {
    this.w = 1,
    this.h = 1,
    this.setup = false,
  });

  final String name;
  final String about;
  final Json tile;
  final int w;
  final int h;

  /// Baru berguna setelah diisi, jadi langsung dibuka untuk diubah.
  final bool setup;
}

Json _button(String label, String icon, String color, Json step,
        {String on = 'tap', List<Json>? states}) =>
    {
      'kind': 'button',
      'props': {'label': label, 'icon': icon, 'color': color, 'states': ?states},
      'triggers': {
        on: [step]
      },
    };

Json _gauge(String name, String label) => {'var': name, 'label': label, 'icon': name};

/// Tampilan awal sebuah meter menurut nilainya.
const gaugeStarts = <String, Map<String, Object>>{
  'cpu': {'label': 'CPU', 'icon': 'cpu'},
  'ram': {'label': 'RAM', 'icon': 'ram'},
  'gpu': {'label': 'GPU', 'icon': 'gpu'},
  'volume': {'label': 'Volume', 'icon': 'volume_up'},
  'cpu_suhu': {'label': 'CPU', 'icon': 'thermometer', 'unit': '°C', 'zones': _hot},
  'gpu_suhu': {'label': 'GPU', 'icon': 'thermometer', 'unit': '°C', 'zones': _hot},
  'gpu_terpanas': {'label': 'Hotspot', 'icon': 'flame', 'unit': '°C', 'max': 110},
  'gpu_kipas': {'label': 'Kipas', 'icon': 'fan', 'unit': ' rpm', 'max': 3500},
  'gpu_watt': {'label': 'Daya', 'icon': 'zap', 'unit': ' W', 'max': 200},
  'hp_baterai': {
    'label': 'HP',
    'icon': 'battery-medium',
    'fill': '#EF4444',
    'zones': [
      {'from': 21, 'color': '#F59E0B'},
      {'from': 41, 'color': '#22C55E'},
    ],
  },
};

const _hot = [
  {'from': 80, 'color': '#F59E0B'},
  {'from': 90, 'color': '#EF4444'},
];

Json _meter(String name) => {'var': name, ...gaugeStarts[name]!};

final presets = <String, List<Preset>>{
  'Tombol': [
    const Preset('Tombol kosong', 'Isi sendiri tampilan dan aksinya', {
      'kind': 'button',
      'props': {'label': 'Baru', 'color': '#2196F3'},
    }, setup: true),
    Preset('Buka aplikasi', 'Aplikasi, game Steam, berkas, atau situs',
        _button('Aplikasi', 'app-window', '#0F766E', newStep('open')), setup: true),
    Preset('Tombol keyboard', 'Menekan kombinasi tombol',
        _button('Hotkey', 'keyboard', '#6366F1', newStep('hotkey')), setup: true),
    Preset('Kunci PC', 'Mengunci layar Windows',
        _button('Kunci', 'lock', '#475569', newStep('power'))),
  ],
  'Suara dan musik': [
    Preset('Putar suara', 'Satu suara dari Soundboard',
        _button('Suara', 'megaphone', '#EF4444', newStep('sound'), on: 'down'), setup: true),
    Preset('Hentikan suara', 'Mematikan semua suara',
        _button('Stop', 'circle-stop', '#475569', newStep('stop_sounds'), on: 'down')),
    const Preset('Pemutar musik', 'Sampul, judul, dan tombolnya', {'kind': 'music'}, w: 2),
    const Preset('Pemutar musik besar', 'Sampul penuh dengan bilah waktu', {'kind': 'music'}, w: 2, h: 2),
    const Preset('Lirik', 'Bergulir mengikuti lagunya', {'kind': 'lyrics'}, w: 2, h: 2),
    Preset('Putar atau jeda', 'Spotify, YouTube, dan lainnya',
        _button('Putar', 'play', '#16803C', newStep('media'))),
    Preset(
        'Lagu berikutnya',
        'Melompat ke lagu selanjutnya',
        _button('Lanjut', 'skip-forward', '#16803C', {
          'action': 'media',
          'args': {'do': 'next'}
        })),
    Preset(
        'Bisukan PC',
        'Berubah merah saat bisu',
        _button(
          'Suara',
          'volume-2',
          '#475569',
          {
            'action': 'volume',
            'args': {'mute': 'toggle'}
          },
          states: [
            {
              'var': 'bisu',
              'is': 'equal',
              'value': 'true',
              'label': 'Bisu',
              'icon': 'volume-x',
              'color': '#EF4444',
            },
          ],
        )),
    const Preset('Slider volume', 'Geser untuk mengatur volume', {
      'kind': 'slider',
      'props': {'label': 'Volume', 'var': 'volume', 'icon': 'volume-2'},
    }, w: 2),
    const Preset('Volume mixer', 'Speaker, mic, dan semua aplikasi', {'kind': 'mixer'}, w: 4, h: 2),
    Preset(
        'Bisukan mic',
        'Berubah merah saat mic mati',
        _button(
          'Mic',
          'mic',
          '#475569',
          {
            'action': 'mix',
            'args': {'target': 'in', 'mute': 'toggle'}
          },
          states: [
            {
              'var': 'mic_bisu',
              'is': 'equal',
              'value': 'true',
              'label': 'Mic mati',
              'icon': 'mic_off',
              'color': '#EF4444',
            },
          ],
        )),
    Preset('Ganti speaker', 'Pindah ke headphone atau speaker lain',
        _button('Speaker', 'speaker', '#475569', newStep('device')), setup: true),
  ],
  'Discord': [
    const Preset('Discord', 'Isi channel, volume tiap orang, dan tombolnya', {'kind': 'discord'}, w: 2, h: 2),
    const Preset('Discord ringkas', 'Channel dan tombol bisu', {'kind': 'discord'}, w: 2),
    const Preset('Mic Discord', 'Keadaan mic yang sebenarnya', {'kind': 'discord'}),
    Preset(
        'Matikan suara Discord',
        'Berubah merah selama tidak mendengar',
        _button('Discord', 'headphones', '#5865F2', newStep('discord_deafen'), states: [
          {
            'var': 'discord_tuli',
            'is': 'equal',
            'value': 'true',
            'label': 'Suara mati',
            'icon': 'headphone-off',
            'color': '#EF4444',
          },
        ])),
    Preset('Masuk voice channel', 'Langsung ke channel pilihan',
        _button('Channel', 'log-in', '#5865F2', newStep('discord_join')), setup: true),
    Preset('Keluar voice channel', 'Meninggalkan panggilan',
        _button('Keluar', 'phone-off', '#475569', newStep('discord_leave'))),
    Preset(
        'Suara ke mic',
        'Soundboard terdengar di Discord atau game',
        _button('Ke mic', 'mic', '#475569', newStep('to_mic'), states: [
          {
            'var': 'suara_ke_mic',
            'is': 'equal',
            'value': 'true',
            'label': 'Ke mic nyala',
            'color': '#16803C',
          },
        ])),
  ],
  'Rekam dan live': [
    const Preset('OBS', 'Scene, rekam, live, dan simpan kejadian', {'kind': 'studio'}, w: 2, h: 2),
    const Preset('OBS ringkas', 'Tombol rekam dan live dengan waktunya', {'kind': 'studio'}, w: 2),
    const Preset('Rekam', 'Satu tombol dengan lama rekamannya', {'kind': 'studio'}),
    const Preset('Sumber OBS', 'Tampilkan atau sembunyikan webcam dan lainnya', {
      'kind': 'studio',
      'props': {'style': 'items'},
    }, w: 2, h: 2),
    const Preset('Suara OBS', 'Volume tiap sumber di rekaman', {
      'kind': 'studio',
      'props': {'style': 'sounds'},
    }, w: 2, h: 2),
    const Preset('Chat', 'Semua platform jadi satu', {'kind': 'chat'}, w: 2, h: 2),
    const Preset('Penonton', 'Jumlah gabungan dan tiap platform', {
      'kind': 'chat',
      'props': {'style': 'viewers'},
    }, w: 2),
    Preset('Ganti scene', 'Langsung ke satu scene',
        _button('Scene', 'clapperboard', '#BE185D', newStep('obs_scene')), setup: true),
    Preset('Rekam dengan waktu', 'Tombol biasa yang warnanya bisa diganti',
        _button('Rekam', 'circle-dot', '#475569', newStep('obs_record'), states: [
          {
            'var': 'obs_rekam',
            'is': 'equal',
            'value': 'true',
            'label': '{{obs_rekam_waktu}}',
            'icon': 'circle-stop',
            'color': '#EF4444',
          },
        ])),
    Preset('Simpan kejadian barusan', 'Dari replay buffer OBS',
        _button('Simpan', 'save', '#BE185D', newStep('obs_save_replay'), on: 'down')),
    Preset('Clip Twitch', 'Kejadian barusan jadi clip',
        _button('Clip', 'scissors', '#9146FF', newStep('twitch_clip'))),
    Preset('TikTok LIVE Studio', 'Lewat pintasan keyboard yang diatur di sana',
        _button('TikTok', 'keyboard', '#475569', newStep('hotkey')), setup: true),
  ],
  'Kerja dan alat': [
    Preset('Mode kerja', 'Buka beberapa program, tutup yang lain',
        _button('Kerja', 'briefcase', '#0F766E', newStep('apps')), setup: true),
    Preset('Folder VS Code', 'Langsung ke satu proyek',
        _button('Proyek', 'code-xml', '#2563EB', newStep('vscode')), setup: true),
    const Preset('Daftar tugas', 'Dicentang dan ditambah dari HP', {'kind': 'todo'}, w: 2, h: 2),
    const Preset('Sisa tugas', 'Jumlahnya, sentuh untuk membuka', {'kind': 'todo'}),
    const Preset('Hitung mundur', 'Berbunyi di PC saat habis', {'kind': 'timer'}),
    const Preset('Hitung mundur besar', 'Dengan tombol tambah satu menit', {'kind': 'timer'}, w: 2, h: 2),
    const Preset('Stopwatch', 'Dengan catatan putaran', {
      'kind': 'timer',
      'props': {'style': 'up'},
    }, w: 2),
    Preset('Jendela ke kiri', 'Jendela yang sedang dipakai',
        _button('Kiri', 'panel-left', '#475569', newStep('window'))),
    Preset(
        'Jendela ke kanan',
        'Jendela yang sedang dipakai',
        _button('Kanan', 'panel-right', '#475569', {
          'action': 'window',
          'args': {'do': 'right'}
        })),
    Preset(
        'Pindah monitor',
        'Jendela yang sedang dipakai',
        _button('Monitor', 'monitor', '#475569', {
          'action': 'window',
          'args': {'do': 'next'}
        })),
    const Preset('Kecerahan monitor', 'Geser untuk mengatur', {
      'kind': 'slider',
      'props': {'label': 'Kecerahan', 'var': 'kecerahan', 'icon': 'sun-dim'},
    }, w: 2),
    Preset('Baterai HP', 'Isi baterai HP yang dipakai menekan deck', {
      'kind': 'gauge',
      'props': {
        'gauges': [_meter('hp_baterai')],
      },
    }),
    Preset('Redupkan HP', 'Langsung ke jam, tanpa menunggu',
        _button('Redup', 'moon', '#334155', newStep('phone'))),
    Preset('Tempel teks', 'Alamat, nomor rekening, atau balasan',
        _button('Tempel', 'clipboard', '#6366F1', newStep('clipboard')), setup: true),
    Preset('Permintaan HTTP', 'Lampu pintar, server, atau API lain',
        _button('Kirim', 'globe', '#0369A1', newStep('http')), setup: true),
  ],
  'Limit AI': [
    const Preset('Claude dan Codex', 'Limit 5 jam dan 7 hari', {'kind': 'limits'}, w: 2, h: 2),
    const Preset('Limit Claude', 'Batang untuk 5 jam dan 7 hari', {
      'kind': 'limits',
      'props': {'source': 'claude'},
    }),
    const Preset('Limit Claude lingkaran', 'Persen di tengah lingkaran', {
      'kind': 'limits',
      'props': {'source': 'claude', 'style': 'ring'},
    }, w: 2),
    const Preset('Limit Codex', 'Batang untuk 5 jam dan 7 hari', {
      'kind': 'limits',
      'props': {'source': 'codex'},
    }),
  ],
  'Kalender': [
    const Preset('Daftar acara', 'Acara hari ini dan seterusnya', {'kind': 'agenda'}, w: 2, h: 2),
    const Preset('Acara berikutnya', 'Judul dan hitung mundurnya', {
      'kind': 'agenda',
      'props': {'style': 'next'},
    }, w: 2),
    const Preset('Kalender bulan ini', 'Titik warna di hari yang ada acaranya', {
      'kind': 'agenda',
      'props': {'style': 'month'},
    }, w: 2, h: 2),
    Preset('Gabung meeting', 'Membuka tautan meeting terdekat di PC',
        _button('Gabung', 'video', '#2563EB', newStep('join'))),
  ],
  'Cuaca': [
    const Preset('Cuaca lengkap', 'Sekarang, per jam, dan per hari', {'kind': 'weather'}, w: 2, h: 2),
    const Preset('Cuaca sekarang', 'Suhu dan keadaan langit', {'kind': 'weather'}),
    const Preset('Cuaca per jam', 'Beberapa jam ke depan', {
      'kind': 'weather',
      'props': {'style': 'hours'},
    }, w: 2),
    const Preset('Cuaca seminggu', 'Suhu dan kemungkinan hujan per hari', {
      'kind': 'weather',
      'props': {'style': 'days'},
    }, w: 2, h: 2),
  ],
  'Info PC': [
    Preset('Meter lengkap', 'CPU, RAM, dan GPU sekaligus', {
      'kind': 'gauge',
      'props': {
        'gauges': [_gauge('cpu', 'CPU'), _gauge('ram', 'RAM'), _gauge('gpu', 'GPU')],
      },
    }, h: 3),
    Preset('Meter CPU dan RAM', 'Dua meter dalam satu widget', {
      'kind': 'gauge',
      'props': {
        'gauges': [_gauge('cpu', 'CPU'), _gauge('ram', 'RAM')],
      },
    }),
    Preset('Meter GPU', 'Beban kartu grafis', {
      'kind': 'gauge',
      'props': {
        'gauges': [_gauge('gpu', 'GPU')],
      },
    }),
    Preset('Suhu PC', 'CPU dan kartu grafis, khusus AMD', {
      'kind': 'gauge',
      'props': {
        'gauges': [_meter('cpu_suhu'), _meter('gpu_suhu')],
      },
    }),
    Preset('Kartu grafis lengkap', 'Beban, suhu, kipas, dan daya, khusus AMD', {
      'kind': 'gauge',
      'props': {
        'gauges': [
          {..._meter('gpu'), 'label': 'Beban'},
          {..._meter('gpu_suhu'), 'label': 'Suhu'},
          _meter('gpu_kipas'),
          _meter('gpu_watt'),
        ],
      },
    }, w: 2, h: 2),
    const Preset('Grafik CPU', 'Satu menit terakhir', {
      'kind': 'chart',
      'props': {'label': 'CPU', 'var': 'cpu'},
    }),
    const Preset('Grafik RAM', 'Satu menit terakhir', {
      'kind': 'chart',
      'props': {'label': 'RAM', 'var': 'ram', 'fill': '#F59E0B'},
    }),
  ],
  'Jam': [
    const Preset('Jam digital', 'Jam dan tanggal', {'kind': 'clock'}, w: 2),
    const Preset('Jam jarum', 'Jam dinding klasik', {
      'kind': 'clock',
      'props': {'style': 'analog'},
    }),
  ],
};

/// Widget yang membunyikan satu suara seketika saat disentuh.
Json soundTile(Json sound) => {
      'kind': 'button',
      'props': {
        'color': colorHex(soundColor(sound['file'])),
        'label': sound['label'],
        ...?(sound['props'] as Map?)?.cast<String, dynamic>(),
      }..remove('volume'),
      'triggers': {
        'down': [
          {
            'action': 'sound',
            'args': {'file': sound['file']}
          }
        ]
      },
    };
