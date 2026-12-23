import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../home_buttons.dart';
import '../model/deck.dart';
import '../theme.dart';
import '../tiles/tile_button.dart' show vibrates;
import 'device.dart';
import 'pairing.dart';
import 'screen_link.dart';

const defaultPort = 47800;

/// PC yang sudah dipasangkan dengan HP ini.
class SavedHost {
  SavedHost({
    required this.id,
    required this.name,
    required this.fingerprint,
    required this.token,
    required this.address,
    required this.port,
  });

  SavedHost.fromJson(Map<String, dynamic> json)
      : id = json['id'],
        name = json['name'],
        fingerprint = json['fingerprint'],
        token = json['token'],
        address = json['address'],
        port = json['port'];

  final String id;
  final String name;
  final String fingerprint;
  final String token;
  String address;
  int port;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'fingerprint': fingerprint,
        'token': token,
        'address': address,
        'port': port,
      };
}

enum LinkState { loading, unpaired, pairing, connecting, connected }

/// Perintah PC untuk membuka folder atau profil lain di HP.
class Jump {
  const Jump({this.folder, this.profile, this.back = false, this.auto = false});

  Jump.of(Map<String, dynamic> message)
      : folder = message['folder'] as String?,
        profile = message['profile'] as String?,
        back = message['back'] == true,
        auto = message['auto'] == true;

  final String? folder;
  final String? profile;

  /// Kembali ke tampilan sebelum pindah otomatis.
  final bool back;

  /// Pindah sendiri, bukan karena tombol yang ditekan.
  final bool auto;
}

/// Menjaga sambungan ke PC: mencari, memasangkan, dan menyambung ulang sendiri.
class HostLink extends ChangeNotifier with ScreenLink {
  LinkState state = LinkState.loading;
  Deck? deck;
  SavedHost? host;
  String? code;
  String? problem;
  final found = <String, FoundHost>{};
  final playing = <String>{};
  final vars = <String, dynamic>{};

  /// Tema pilihan pengguna yang diatur di PC.
  Map<String, dynamic> look = const {};

  /// Pilihan yang hanya berlaku di HP ini.
  Map<String, dynamic> prefs = const {};
  final notices = StreamController<String>.broadcast();

  /// Folder yang diminta dibuka oleh sebuah aksi.
  final jumps = StreamController<Jump>.broadcast();

  /// `true` meredupkan layar sekarang, `false` membangunkannya.
  final rests = StreamController<bool>.broadcast();

  /// Yang terlihat selagi layar deck tertutup, misalnya oleh jam.
  Set<String>? _cover;
  Set<String> _shown = const {};
  ({int level, bool charging})? _battery;
  String? _buttons;

  StreamSubscription<FoundHost>? _search;
  WebSocket? _socket;
  Timer? _retry;
  int _failures = 0;
  int _attempt = 0;

  Future<void> start() async {
    final saved = jsonDecode(await Device.load() ?? '{}') as Map<String, dynamic>;
    if (saved['host'] case final Map<String, dynamic> known) host = SavedHost.fromJson(known);
    if (await Device.cache() case final path?) feeds.assets.kept = Directory('$path/berkas');
    prefs = saved['prefs'] ?? const {};
    look = saved['look'] ?? const {};
    _applyPrefs();
    Device.battery().listen(_noteBattery, onError: (_) {});
    _listen();
    if (host == null) {
      _set(LinkState.unpaired);
    } else {
      _connect();
    }
  }

  void _listen() {
    _search?.cancel();
    _search = Device.discover().listen((pc) {
      found[pc.id] = pc;
      final host = this.host;
      if (host != null && pc.id == host.id && state != LinkState.connected) {
        final moved = pc.address != host.address || pc.port != host.port;
        host
          ..address = pc.address
          ..port = pc.port;
        if (moved) {
          _save();
          _connect();
        }
      }
      notifyListeners();
    }, onError: (_) {
      problem = 'Pencarian otomatis gagal. Isi alamat IP PC di bawah.';
      notifyListeners();
    });
  }

  /// Dipanggil saat aplikasi dibuka lagi, supaya tidak menunggu jeda percobaan berikutnya.
  void wake() {
    if (host != null && state == LinkState.connecting) {
      _failures = 0;
      _connect();
    }
  }

  @override
  bool send(Map<String, dynamic> message) {
    final socket = _socket;
    socket?.add(jsonEncode(message));
    return socket != null;
  }

  @override
  void see(Set<String> kinds) {
    _shown = kinds;
    super.see(_cover ?? kinds);
  }

  /// Layar deck tertutup, jadi PC cukup mengirim data untuk [kinds]. Kosong berarti terbuka lagi.
  void cover(Set<String>? kinds) {
    _cover = kinds;
    super.see(kinds ?? _shown);
  }

  void _noteBattery(({int level, bool charging}) now) {
    _battery = now;
    _tellBattery();
    _ownVars();
    notifyListeners();
  }

  void _tellBattery() {
    if (_battery case (:final level, :final charging)) {
      send({'t': 'battery', 'level': level, 'charging': charging});
    }
  }

  /// Di layar ini yang tampil baterai HP ini, walau ada HP lain yang tersambung.
  void _ownVars() {
    if (_battery case (:final level, :final charging)) {
      vars.addAll({'hp_baterai': level, 'hp_mengisi': charging});
    }
  }

  void _obey(String what, Object? value) {
    switch (what) {
      case 'rest':
        rests.add(true);
      case 'wake':
        rests.add(false);
      case 'vibrate':
        unawaited(Device.vibrate('$value'));
      case 'brightness':
        setPref('brightness', value);
      case 'rotation' when value is String:
        setPref('rotation', value);
    }
  }

  Future<void> forget() async {
    host = null;
    deck = null;
    await _save();
    await _drop();
    _set(LinkState.unpaired);
  }

  Future<void> pair(String address, int port) async {
    final attempt = await _drop();
    problem = null;
    code = null;
    _set(LinkState.pairing);
    final nonce = randomBytes(16);
    List<int>? fingerprint;
    try {
      final socket = await _open(address, port, (seen) {
        fingerprint = seen;
        return true;
      });
      if (attempt != _attempt) {
        unawaited(socket.close());
        return;
      }
      _socket = socket;
      final commit = toHex(sha256.convert(nonce).bytes);
      send({'t': 'pair_start', 'name': await Device.name(), 'commit': commit});
      await for (final raw in socket) {
        if (attempt != _attempt) return;
        final message = jsonDecode(raw as String) as Map<String, dynamic>;
        switch (message['t']) {
          case 'pair_nonce':
            code = pairingCode(fingerprint!, nonce, fromHex(message['nonce']));
            send({'t': 'pair_reveal', 'nonce': toHex(nonce)});
            notifyListeners();
          case 'paired':
            host = SavedHost(
              id: message['id'],
              name: message['host'],
              fingerprint: toHex(fingerprint!),
              token: message['token'],
              address: address,
              port: port,
            );
            await _save();
            code = null;
            _connect();
            return;
          case 'denied':
            problem = switch (message['why']) {
              'closed' => 'PC belum menerima HP baru. Klik ikon Rusdi Deck di pojok kanan bawah '
                  'PC, pilih "Tambah HP", lalu coba lagi.',
              'wait' => 'PC baru saja menerima permintaan lain. Tunggu 20 detik, lalu coba lagi.',
              _ => 'Ditolak di PC. Tunggu 20 detik sebelum mencoba lagi.',
            };
        }
      }
      if (attempt != _attempt) return;
      problem ??= 'Sambungan terputus sebelum selesai. Coba lagi.';
    } on Exception {
      if (attempt != _attempt) return;
      problem = 'PC di $address tidak menjawab. Pastikan Rusdi Deck jalan dan satu WiFi.';
    }
    code = null;
    _socket = null;
    _set(LinkState.unpaired);
  }

  Future<void> cancelPairing() async {
    await _drop();
    code = null;
    _set(LinkState.unpaired);
  }

  Future<void> _connect() async {
    final attempt = await _drop();
    final host = this.host;
    if (host == null) return;
    _set(LinkState.connecting);
    try {
      final socket =
          await _open(host.address, host.port, (seen) => toHex(seen) == host.fingerprint);
      if (attempt != _attempt) {
        unawaited(socket.close());
        return;
      }
      _socket = socket;
      send({'t': 'hello', 'token': host.token});
      await for (final raw in socket) {
        if (attempt != _attempt) return;
        _receive(jsonDecode(raw as String));
      }
    } on Exception {
      // Dicoba lagi di bawah.
    }
    if (attempt != _attempt || this.host == null) return;
    _socket = null;
    playing.clear();
    linkClosed();
    _set(LinkState.connecting);
    _failures++;
    _retry = Timer(Duration(milliseconds: 500 * _failures.clamp(1, 10)), () {
      // Pencarian dimulai ulang karena IP PC mungkin berubah.
      if (_failures % 4 == 0) _listen();
      _connect();
    });
  }

  void _receive(Map<String, dynamic> message) {
    if (receiveShared(message)) return;
    switch (message['t']) {
      case 'welcome':
        _takeDeck(message);
        playing.clear();
        _failures = 0;
        linkOpened();
        _tellBattery();
        _set(LinkState.connected);
      case 'deck':
        _takeDeck(message);
        notifyListeners();
      case 'sound':
        final tile = message['tile'] as String;
        message['on'] == true ? playing.add(tile) : playing.remove(tile);
        notifyListeners();
      case 'vars':
        vars.addAll(message['set']);
        _ownVars();
        notifyListeners();
      case 'go':
        jumps.add(Jump.of(message));
      case 'phone':
        _obey('${message['do']}', message['value']);
      case 'notice':
        notices.add(message['text']);
      case 'denied':
        problem = 'PC tidak mengenali HP ini lagi. Sambungkan ulang.';
        unawaited(forget());
    }
  }

  Future<int> _drop() async {
    _retry?.cancel();
    final attempt = ++_attempt;
    final socket = _socket;
    _socket = null;
    unawaited(socket?.close().catchError((_) => null) ?? Future.value());
    return attempt;
  }

  Future<void> _save() =>
      Device.save(jsonEncode({'host': host, 'prefs': prefs, 'look': look}));

  void setPref(String name, Object? value) {
    prefs = {...prefs, name: ?value};
    if (value == null) prefs.remove(name);
    _applyPrefs();
    unawaited(_save());
    notifyListeners();
  }

  void _applyPrefs() {
    vibrates = prefs['vibrate'] != false;
    SystemChrome.setPreferredOrientations(switch (prefs['rotation']) {
      'landscape' => [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight],
      'portrait' => [DeviceOrientation.portraitUp],
      _ => const [],
    });
  }

  void _takeDeck(Map<String, dynamic> message) {
    deck = Deck.fromJson(message['deck']);
    vars.addAll(message['vars'] ?? const {});
    _ownVars();
    final next = message['look'] as Map<String, dynamic>? ?? const {};
    if (jsonEncode(next) != jsonEncode(look)) {
      look = next;
      unawaited(_save());
    }
    _keepButtons();
  }

  /// Menyimpan tombol untuk widget di layar utama HP, yang jalan tanpa aplikasi ini.
  void _keepButtons() {
    final next = jsonEncode(homeButtons(deck!, colorsFor(look, Brightness.dark)));
    if (next == _buttons) return;
    _buttons = next;
    unawaited(Device.saveButtons(next));
  }

  void _set(LinkState next) {
    state = next;
    unawaited(Device.keepAwake(next == LinkState.connected));
    notifyListeners();
  }

  /// Sertifikat PC dibuat sendiri, jadi yang dipercaya adalah sidik jarinya.
  static Future<WebSocket> _open(String address, int port, bool Function(List<int>) trust) async {
    final client = HttpClient(context: SecurityContext(withTrustedRoots: false))
      ..connectionTimeout = const Duration(seconds: 4)
      ..badCertificateCallback = (cert, _, _) => trust(sha256.convert(cert.der).bytes);
    final socket = await WebSocket.connect('wss://$address:$port/ws', customClient: client)
        .timeout(const Duration(seconds: 6));
    socket.pingInterval = const Duration(seconds: 8);
    return socket;
  }
}
