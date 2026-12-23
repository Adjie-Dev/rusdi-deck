import 'package:flutter/services.dart';

/// Kode tombol USB HID ke nama yang dikenal host.
const _named = {
  0x28: 'enter', 0x29: 'esc', 0x2a: 'backspace', 0x2b: 'tab', 0x2c: 'space', //
  0x2d: 'minus', 0x2e: 'plus', 0x2f: 'bracketleft', 0x30: 'bracketright', 0x31: 'backslash',
  0x33: 'semicolon', 0x34: 'quote', 0x35: 'backquote', 0x36: 'comma', 0x37: 'period',
  0x38: 'slash', 0x39: 'capslock', 0x46: 'printscreen', 0x47: 'scrolllock', 0x48: 'pause',
  0x49: 'insert', 0x4a: 'home', 0x4b: 'pageup', 0x4c: 'delete', 0x4d: 'end', 0x4e: 'pagedown',
  0x4f: 'right', 0x50: 'left', 0x51: 'down', 0x52: 'up', 0x53: 'numlock', 0x54: 'numdivide',
  0x55: 'nummultiply', 0x56: 'numsubtract', 0x57: 'numadd', 0x58: 'enter', 0x63: 'numdecimal',
  0x65: 'menu', 0xe0: 'ctrl', 0xe1: 'shift', 0xe2: 'alt', 0xe3: 'win', 0xe4: 'ctrl',
  0xe5: 'shift', 0xe6: 'alt', 0xe7: 'win',
};

const modifierKeys = ['ctrl', 'shift', 'alt', 'win'];

String? keyName(PhysicalKeyboardKey key) {
  if (key.usbHidUsage >> 16 != 0x07) return null;
  final code = key.usbHidUsage & 0xffff;
  return switch (code) {
    >= 0x04 && <= 0x1d => String.fromCharCode(0x61 + code - 0x04),
    >= 0x1e && <= 0x27 => '${(code - 0x1d) % 10}',
    >= 0x3a && <= 0x45 => 'f${code - 0x39}',
    >= 0x68 && <= 0x73 => 'f${code - 0x5b}',
    >= 0x59 && <= 0x62 => 'num${(code - 0x58) % 10}',
    _ => _named[code],
  };
}

/// Urutan tetap: pengubah dulu, lalu tombol utamanya.
String comboOf(Iterable<PhysicalKeyboardKey> pressed) {
  final names = {for (final key in pressed) ?keyName(key)};
  return [
    ...modifierKeys.where(names.contains),
    ...names.where((n) => !modifierKeys.contains(n)),
  ].join('+');
}
