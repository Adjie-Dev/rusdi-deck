import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'host_port.dart';

/// Sambungan editor ke Rusdi Deck yang jalan di PC yang sama.
class LocalLink extends HostPort {
  LocalLink(this._key) {
    _open();
  }

  static final _address = 'ws://127.0.0.1:47801/ws';
  static const _retry = Duration(milliseconds: 500);

  final String _key;
  final _notices = StreamController<String>.broadcast();
  final _jumps = StreamController<String>.broadcast();
  WebSocket? _socket;

  @override
  Stream<String> get notices => _notices.stream;

  @override
  Stream<String> get jumps => _jumps.stream;

  Future<void> _open() async {
    try {
      final socket = await WebSocket.connect(_address).timeout(const Duration(seconds: 3));
      _socket = socket;
      send({'t': 'hello', 'key': _key});
      await for (final message in socket) {
        _receive(jsonDecode(message as String));
      }
    } on Exception {
      // Rusdi Deck belum jalan atau baru saja ditutup. Dicoba lagi di bawah.
    }
    _socket = null;
    live.silence();
    linkClosed();
    if (state == PortState.denied) return;
    if (state != PortState.offline) {
      state = PortState.offline;
      notifyListeners();
    }
    Timer(_retry, _open);
  }

  void _receive(Map<String, dynamic> message) {
    if (receiveShared(message)) return;
    switch (message['t']) {
      case 'state':
        info = message;
        if (state != PortState.online) linkOpened();
        state = PortState.online;
        notifyListeners();
      case 'vars':
        live.take(message['set']);
      case 'sound':
        live.sound(message['tile'], on: message['on'] == true);
      case 'go':
        if (message['folder'] case final String folder) _jumps.add(folder);
      case 'denied':
        state = PortState.denied;
        notifyListeners();
      case 'notice':
        _notices.add(message['text']);
    }
  }

  @override
  bool send(Map<String, dynamic> message) {
    final socket = _socket;
    if (socket == null || socket.readyState != WebSocket.open) return false;
    socket.add(jsonEncode(message));
    return true;
  }
}
