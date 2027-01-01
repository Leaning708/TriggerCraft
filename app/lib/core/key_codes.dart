import 'package:flutter/services.dart';

class KeyDef {
  final String code;
  final String label;
  final int vk;
  final bool isModifier;

  const KeyDef(this.code, this.label, this.vk, {this.isModifier = false});
}

class KeyCatalog {
  static const List<KeyDef> modifiers = [
    KeyDef('LeftCtrl', 'Ctrl', 0xA2, isModifier: true),
    KeyDef('LeftShift', 'Shift', 0xA0, isModifier: true),
    KeyDef('LeftAlt', 'Alt', 0xA4, isModifier: true),
    KeyDef('LeftWin', 'Win', 0x5B, isModifier: true),
    KeyDef('RightCtrl', 'RCtrl', 0xA3, isModifier: true),
    KeyDef('RightShift', 'RShift', 0xA1, isModifier: true),
    KeyDef('RightAlt', 'RAlt', 0xA5, isModifier: true),
    KeyDef('RightWin', 'RWin', 0x5C, isModifier: true),
  ];

  static const List<KeyDef> hotkeyCandidates = [
    KeyDef('F1', 'F1', 0x70),
    KeyDef('F2', 'F2', 0x71),
    KeyDef('F3', 'F3', 0x72),
    KeyDef('F4', 'F4', 0x73),
    KeyDef('F5', 'F5', 0x74),
    KeyDef('F6', 'F6', 0x75),
    KeyDef('F7', 'F7', 0x76),
    KeyDef('F8', 'F8', 0x77),
    KeyDef('F9', 'F9', 0x78),
    KeyDef('F10', 'F10', 0x79),
    KeyDef('F11', 'F11', 0x7A),
    KeyDef('F12', 'F12', 0x7B),
    KeyDef('Insert', 'Insert', 0x2D),
    KeyDef('Home', 'Home', 0x24),
    KeyDef('End', 'End', 0x23),
    KeyDef('PageUp', 'PageUp', 0x21),
    KeyDef('PageDown', 'PageDown', 0x22),
    KeyDef('Pause', 'Pause', 0x13),
  ];

  static const List<KeyDef> all = [
    ...modifiers,
    KeyDef('A', 'A', 0x41),
    KeyDef('B', 'B', 0x42),
    KeyDef('C', 'C', 0x43),
    KeyDef('D', 'D', 0x44),
    KeyDef('E', 'E', 0x45),
    KeyDef('F', 'F', 0x46),
    KeyDef('G', 'G', 0x47),
    KeyDef('H', 'H', 0x48),
    KeyDef('I', 'I', 0x49),
    KeyDef('J', 'J', 0x4A),
    KeyDef('K', 'K', 0x4B),
    KeyDef('L', 'L', 0x4C),
    KeyDef('M', 'M', 0x4D),
    KeyDef('N', 'N', 0x4E),
    KeyDef('O', 'O', 0x4F),
    KeyDef('P', 'P', 0x50),
    KeyDef('Q', 'Q', 0x51),
    KeyDef('R', 'R', 0x52),
    KeyDef('S', 'S', 0x53),
    KeyDef('T', 'T', 0x54),
    KeyDef('U', 'U', 0x55),
    KeyDef('V', 'V', 0x56),
    KeyDef('W', 'W', 0x57),
    KeyDef('X', 'X', 0x58),
    KeyDef('Y', 'Y', 0x59),
    KeyDef('Z', 'Z', 0x5A),
    KeyDef('Digit0', '0', 0x30),
    KeyDef('Digit1', '1', 0x31),
    KeyDef('Digit2', '2', 0x32),
    KeyDef('Digit3', '3', 0x33),
    KeyDef('Digit4', '4', 0x34),
    KeyDef('Digit5', '5', 0x35),
    KeyDef('Digit6', '6', 0x36),
    KeyDef('Digit7', '7', 0x37),
    KeyDef('Digit8', '8', 0x38),
    KeyDef('Digit9', '9', 0x39),
    ...hotkeyCandidates,
    KeyDef('Space', 'Space', 0x20),
    KeyDef('Enter', 'Enter', 0x0D),
    KeyDef('Tab', 'Tab', 0x09),
    KeyDef('Escape', 'Esc', 0x1B),
    KeyDef('Backspace', 'Backspace', 0x08),
    KeyDef('Delete', 'Delete', 0x2E),
    KeyDef('ArrowUp', '↑', 0x26),
    KeyDef('ArrowDown', '↓', 0x28),
    KeyDef('ArrowLeft', '←', 0x25),
    KeyDef('ArrowRight', '→', 0x27),
    KeyDef('CapsLock', 'CapsLock', 0x14),
    KeyDef('Minus', '-', 0xBD),
    KeyDef('Equal', '=', 0xBB),
    KeyDef('BracketLeft', '[', 0xDB),
    KeyDef('BracketRight', ']', 0xDD),
    KeyDef('Backslash', '\\', 0xDC),
    KeyDef('Semicolon', ';', 0xBA),
    KeyDef('Quote', "'", 0xDE),
    KeyDef('Comma', ',', 0xBC),
    KeyDef('Period', '.', 0xBE),
    KeyDef('Slash', '/', 0xBF),
    KeyDef('Backquote', '`', 0xC0),
    KeyDef('Numpad0', 'Num 0', 0x60),
    KeyDef('Numpad1', 'Num 1', 0x61),
    KeyDef('Numpad2', 'Num 2', 0x62),
    KeyDef('Numpad3', 'Num 3', 0x63),
    KeyDef('Numpad4', 'Num 4', 0x64),
    KeyDef('Numpad5', 'Num 5', 0x65),
    KeyDef('Numpad6', 'Num 6', 0x66),
    KeyDef('Numpad7', 'Num 7', 0x67),
    KeyDef('Numpad8', 'Num 8', 0x68),
    KeyDef('Numpad9', 'Num 9', 0x69),
    KeyDef('NumpadAdd', 'Num +', 0x6B),
    KeyDef('NumpadSubtract', 'Num -', 0x6D),
    KeyDef('NumpadMultiply', 'Num *', 0x6A),
    KeyDef('NumpadDivide', 'Num /', 0x6F),
    KeyDef('NumpadDecimal', 'Num .', 0x6E),
  ];

  static final List<KeyDef> mainKeys =
      all.where((k) => !k.isModifier).toList(growable: false);

  static final Map<String, KeyDef> _byCode = {
    for (final k in all) k.code: k,
  };

  static final Map<int, KeyDef> _byVk = {
    for (final k in all) k.vk: k,
  };

  static KeyDef? byCode(String code) => _byCode[code];
  static KeyDef? byVk(int vk) => _byVk[vk];

  static String labelOf(String code) => _byCode[code]?.label ?? code;
  static String labelOfVk(int vk) => _byVk[vk]?.label ?? 'VK_${vk.toRadixString(16).toUpperCase()}';
  static int vkOf(String code) => _byCode[code]?.vk ?? 0;

  static bool isModifierCode(String code) => _byCode[code]?.isModifier ?? false;

  static String? fromLogicalKey(LogicalKeyboardKey key) {
    final map = <LogicalKeyboardKey, String>{
      LogicalKeyboardKey.keyA: 'A',
      LogicalKeyboardKey.keyB: 'B',
      LogicalKeyboardKey.keyC: 'C',
      LogicalKeyboardKey.keyD: 'D',
      LogicalKeyboardKey.keyE: 'E',
      LogicalKeyboardKey.keyF: 'F',
      LogicalKeyboardKey.keyG: 'G',
      LogicalKeyboardKey.keyH: 'H',
      LogicalKeyboardKey.keyI: 'I',
      LogicalKeyboardKey.keyJ: 'J',
      LogicalKeyboardKey.keyK: 'K',
      LogicalKeyboardKey.keyL: 'L',
      LogicalKeyboardKey.keyM: 'M',
      LogicalKeyboardKey.keyN: 'N',
      LogicalKeyboardKey.keyO: 'O',
      LogicalKeyboardKey.keyP: 'P',
      LogicalKeyboardKey.keyQ: 'Q',
      LogicalKeyboardKey.keyR: 'R',
      LogicalKeyboardKey.keyS: 'S',
      LogicalKeyboardKey.keyT: 'T',
      LogicalKeyboardKey.keyU: 'U',
      LogicalKeyboardKey.keyV: 'V',
      LogicalKeyboardKey.keyW: 'W',
      LogicalKeyboardKey.keyX: 'X',
      LogicalKeyboardKey.keyY: 'Y',
      LogicalKeyboardKey.keyZ: 'Z',
      LogicalKeyboardKey.digit0: 'Digit0',
      LogicalKeyboardKey.digit1: 'Digit1',
      LogicalKeyboardKey.digit2: 'Digit2',
      LogicalKeyboardKey.digit3: 'Digit3',
      LogicalKeyboardKey.digit4: 'Digit4',
      LogicalKeyboardKey.digit5: 'Digit5',
      LogicalKeyboardKey.digit6: 'Digit6',
      LogicalKeyboardKey.digit7: 'Digit7',
      LogicalKeyboardKey.digit8: 'Digit8',
      LogicalKeyboardKey.digit9: 'Digit9',
      LogicalKeyboardKey.f1: 'F1',
      LogicalKeyboardKey.f2: 'F2',
      LogicalKeyboardKey.f3: 'F3',
      LogicalKeyboardKey.f4: 'F4',
      LogicalKeyboardKey.f5: 'F5',
      LogicalKeyboardKey.f6: 'F6',
      LogicalKeyboardKey.f7: 'F7',
      LogicalKeyboardKey.f8: 'F8',
      LogicalKeyboardKey.f9: 'F9',
      LogicalKeyboardKey.f10: 'F10',
      LogicalKeyboardKey.f11: 'F11',
      LogicalKeyboardKey.f12: 'F12',
      LogicalKeyboardKey.space: 'Space',
      LogicalKeyboardKey.enter: 'Enter',
      LogicalKeyboardKey.tab: 'Tab',
      LogicalKeyboardKey.escape: 'Escape',
      LogicalKeyboardKey.backspace: 'Backspace',
      LogicalKeyboardKey.delete: 'Delete',
      LogicalKeyboardKey.insert: 'Insert',
      LogicalKeyboardKey.home: 'Home',
      LogicalKeyboardKey.end: 'End',
      LogicalKeyboardKey.pageUp: 'PageUp',
      LogicalKeyboardKey.pageDown: 'PageDown',
      LogicalKeyboardKey.arrowUp: 'ArrowUp',
      LogicalKeyboardKey.arrowDown: 'ArrowDown',
      LogicalKeyboardKey.arrowLeft: 'ArrowLeft',
      LogicalKeyboardKey.arrowRight: 'ArrowRight',
      LogicalKeyboardKey.controlLeft: 'LeftCtrl',
      LogicalKeyboardKey.controlRight: 'RightCtrl',
      LogicalKeyboardKey.shiftLeft: 'LeftShift',
      LogicalKeyboardKey.shiftRight: 'RightShift',
      LogicalKeyboardKey.altLeft: 'LeftAlt',
      LogicalKeyboardKey.altRight: 'RightAlt',
      LogicalKeyboardKey.metaLeft: 'LeftWin',
      LogicalKeyboardKey.metaRight: 'RightWin',
      LogicalKeyboardKey.capsLock: 'CapsLock',
      LogicalKeyboardKey.pause: 'Pause',
      LogicalKeyboardKey.minus: 'Minus',
      LogicalKeyboardKey.equal: 'Equal',
      LogicalKeyboardKey.bracketLeft: 'BracketLeft',
      LogicalKeyboardKey.bracketRight: 'BracketRight',
      LogicalKeyboardKey.backslash: 'Backslash',
      LogicalKeyboardKey.semicolon: 'Semicolon',
      LogicalKeyboardKey.quote: 'Quote',
      LogicalKeyboardKey.comma: 'Comma',
      LogicalKeyboardKey.period: 'Period',
      LogicalKeyboardKey.slash: 'Slash',
      LogicalKeyboardKey.backquote: 'Backquote',
      LogicalKeyboardKey.numpad0: 'Numpad0',
      LogicalKeyboardKey.numpad1: 'Numpad1',
      LogicalKeyboardKey.numpad2: 'Numpad2',
      LogicalKeyboardKey.numpad3: 'Numpad3',
      LogicalKeyboardKey.numpad4: 'Numpad4',
      LogicalKeyboardKey.numpad5: 'Numpad5',
      LogicalKeyboardKey.numpad6: 'Numpad6',
      LogicalKeyboardKey.numpad7: 'Numpad7',
      LogicalKeyboardKey.numpad8: 'Numpad8',
      LogicalKeyboardKey.numpad9: 'Numpad9',
      LogicalKeyboardKey.numpadAdd: 'NumpadAdd',
      LogicalKeyboardKey.numpadSubtract: 'NumpadSubtract',
      LogicalKeyboardKey.numpadMultiply: 'NumpadMultiply',
      LogicalKeyboardKey.numpadDivide: 'NumpadDivide',
      LogicalKeyboardKey.numpadDecimal: 'NumpadDecimal',
    };
    return map[key];
  }
}

String mouseButtonLabel(String button) {
  switch (button) {
    case 'Left':
      return '左键';
    case 'Right':
      return '右键';
    case 'Middle':
      return '中键';
    case 'X1':
      return '侧键1';
    case 'X2':
      return '侧键2';
    default:
      return button;
  }
}

String formatDurationMs(int ms) {
  final totalSec = ms ~/ 1000;
  final hours = totalSec ~/ 3600;
  final minutes = (totalSec % 3600) ~/ 60;
  final seconds = totalSec % 60;
  final mm = minutes.toString().padLeft(2, '0');
  final ss = seconds.toString().padLeft(2, '0');
  if (hours > 0) {
    final hh = hours.toString().padLeft(2, '0');
    return '$hh:$mm:$ss';
  }
  return '$mm:$ss';
}
