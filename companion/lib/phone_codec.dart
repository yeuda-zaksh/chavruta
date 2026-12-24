import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'protocol.dart';

/// קידוד קצר של הודעות הסנכרון, למעבר בשיחת טלפון.
///
/// בשיחה עוברים פחות מ-100 בתים בשנייה, והודעת JSON חתומה היא כ-400.
/// כאן אותה הודעה היא 8–10 בתים, מפני שהקישור אמין ושומר על הסדר, ולכן
/// שני הצדדים זוכרים מה כבר נאמר:
/// - שם ספר נשלח במלואו פעם אחת, ואחר כך כמספר בן 6 ביטים.
/// - מקום נשלח כהפרש מהמקום הקודם באותו ספר.
/// - מזהה השולח, שמו ושעת הבסיס נשלחים רק בפתיחה.
///
/// כל מנה נחתמת יחד עם המספר הסידורי שלה, כך שמנה חסרה, חוזרת או מקוד
/// אחר נדחית. החתימה קצרה מזו שברשת, כי כל ניסיון זיוף עולה כאן שידור שלם.
const int phoneTagBytes = 4;

/// הגודל המרבי של מנת שולחן: מה שנכנס בשידור אחד, כדי שמעבר דף לא ימתין
/// לרשימת ספרים ארוכה.
const int phonePacketBytes = 45;

const int _version = 1;
const int _maxBooks = 64;
const String _letters = 'אבגדהוזחטיךכלםמןנסעףפץצקרשת "\'';
const int _escape = 30, _end = 31;

enum PhonePacketKind { hello, location, desk, readiness, alive, farewell }

/// מנה שפוענחה. רק השדות של הסוג שלה מלאים.
class PhonePacket {
  PhonePacket(this.kind);

  final PhonePacketKind kind;

  /// בפתיחה: השולח מבקש שגם הצד הזה יפתח מחדש.
  bool wantsHello = false;
  int sentAtMs = 0;
  SyncLocation? location;
  List<DeskEntry> entries = const [];
  Map<String, Object?>? readiness;
}

class _BitWriter {
  final List<bool> _bits = [];

  int get length => _bits.length;

  void bits(int value, int count) {
    for (var i = count - 1; i >= 0; i--) {
      _bits.add((value >> i) & 1 == 1);
    }
  }

  void flag(bool value) => _bits.add(value);

  /// מספר אי-שלילי: 3 ביטים בכל פעם, וביט שאומר אם יש עוד.
  void number(int value) {
    while (value > 7) {
      bits(8 | (value & 7), 4);
      value >>= 3;
    }
    bits(value, 4);
  }

  void signed(int value) => number(value < 0 ? -value * 2 - 1 : value * 2);

  /// אות עברית היא 5 ביטים, ו-ASCII הוא 7. הסיום מסומן, ולכן אין שדה אורך.
  void text(String value) {
    final ascii = value.runes.every((r) => r > 0 && r < 128);
    final hebrew = value.runes.every((r) => _letters.runes.contains(r));
    flag(ascii && !hebrew);
    if (ascii && !hebrew) {
      for (final rune in value.runes) {
        bits(rune, 7);
      }
      bits(0, 7);
      return;
    }
    for (final rune in value.runes) {
      final at = _letters.indexOf(String.fromCharCode(rune));
      if (at >= 0) {
        bits(at, 5);
      } else {
        bits(_escape, 5);
        flag(rune < 128);
        bits(rune, rune < 128 ? 7 : 21);
      }
    }
    bits(_end, 5);
  }

  void add(_BitWriter other) => _bits.addAll(other._bits);

  Uint8List toBytes() {
    final bytes = Uint8List((_bits.length + 7) ~/ 8);
    for (var i = 0; i < _bits.length; i++) {
      if (_bits[i]) bytes[i >> 3] |= 0x80 >> (i & 7);
    }
    return bytes;
  }
}

class _BitReader {
  _BitReader(this._bytes);

  final List<int> _bytes;
  int _at = 0;

  int bits(int count) {
    var value = 0;
    for (var i = 0; i < count; i++, _at++) {
      value = value << 1 | (_bytes[_at >> 3] >> (7 - (_at & 7)) & 1);
    }
    return value;
  }

  bool flag() => bits(1) == 1;

  int number() {
    var value = 0;
    for (var shift = 0; ; shift += 3) {
      final group = bits(4);
      value |= (group & 7) << shift;
      if (group < 8) return value;
    }
  }

  int signed() {
    final value = number();
    return value.isOdd ? -(value + 1) ~/ 2 : value ~/ 2;
  }

  String text() {
    final out = StringBuffer();
    if (flag()) {
      for (var c = bits(7); c != 0; c = bits(7)) {
        out.writeCharCode(c);
      }
      return out.toString();
    }
    while (true) {
      final symbol = bits(5);
      if (symbol == _end) return out.toString();
      if (symbol == _escape) {
        out.writeCharCode(bits(flag() ? 7 : 21));
      } else {
        out.write(_letters[symbol]);
      }
    }
  }
}

/// מה ששני הצדדים זוכרים על כיוון אחד. מתאפס בכל פתיחה.
class _Memory {
  final List<String> books = [];
  final Map<String, int> index = {};
  int _total = 0;
  int counter = 0;
  int baseMs = 0;
  String book = '';
  String ref = '';

  void remember(String bookId) {
    if (books.contains(bookId)) return;
    if (books.length < _maxBooks) {
      books.add(bookId);
    } else {
      index.remove(books[_total % _maxBooks]);
      books[_total % _maxBooks] = bookId;
    }
    _total++;
  }
}

List<int> _tag(String room, int counter, List<int> body) {
  final mac = Hmac(sha256, utf8.encode('chavruta-phone:$room'));
  final head = [for (var s = 24; s >= 0; s -= 8) counter >> s & 255];
  return mac.convert([...head, ...body]).bytes.sublist(0, phoneTagBytes);
}

class PhoneEncoder {
  PhoneEncoder(this.room, this.selfId);

  final String room;
  final String selfId;
  _Memory _memory = _Memory();

  Uint8List _seal(_BitWriter writer) {
    final body = writer.toBytes();
    return Uint8List.fromList([
      ...body,
      ..._tag(room, _memory.counter++, body),
    ]);
  }

  _BitWriter _open(PhonePacketKind kind) => _BitWriter()..bits(kind.index, 3);

  Uint8List hello(String name, int nowMs, {bool wantsHello = false}) {
    _memory = _Memory()..baseMs = nowMs;
    final w = _open(PhonePacketKind.hello)
      ..bits(_version, 3)
      ..flag(wantsHello)
      ..bits(nowMs, 48)
      ..text(selfId)
      ..text(name);
    return _seal(w);
  }

  void _book(_BitWriter w, String bookId) {
    final at = _memory.books.indexOf(bookId);
    w.flag(at >= 0);
    if (at >= 0) {
      w.bits(at, 6);
    } else {
      w.text(bookId);
    }
  }

  Uint8List location(SyncLocation location) {
    final w = _open(PhonePacketKind.location);
    final book = location.bookId;
    _book(w, book);
    _memory.remember(book);
    w.signed(location.index - (_memory.index[book] ?? 0));
    _memory.index[book] = location.index;

    // הכותרת דומה כמעט תמיד לקודמת ("ברכות ב א" ← "ברכות ב ב"), ובפעם
    // הראשונה היא מתחילה בשם הספר.
    final before = _memory.book == book ? _memory.ref : book;
    final ref = location.ref ?? '';
    w.flag(ref.isNotEmpty);
    if (ref.isNotEmpty) {
      final old = before.runes.toList(), now = ref.runes.toList();
      var same = 0;
      while (same < old.length && same < now.length && old[same] == now[same]) {
        same++;
      }
      w
        ..number(same)
        ..text(String.fromCharCodes(now.skip(same)));
      _memory.ref = ref;
    } else {
      _memory.ref = book;
    }
    _memory.book = book;
    return _seal(w);
  }

  /// מקודד כמה פריטים שנכנסים במנה אחת, ולפחות אחד.
  ({Uint8List bytes, int count}) desk(List<DeskEntry> entries, String peerId) {
    final w = _open(PhonePacketKind.desk);
    var count = 0;
    for (final entry in entries) {
      final one = _BitWriter()..flag(true);
      _book(one, entry.bookId);
      one
        ..flag(entry.open)
        ..number(entry.index)
        ..signed(entry.stamp - _memory.baseMs);
      final by = entry.by == selfId ? 0 : (entry.by == peerId ? 1 : 2);
      one.bits(by, 2);
      if (by == 2) one.text(entry.by);
      final bytes = (w.length + one.length + 8) ~/ 8 + phoneTagBytes;
      if (count > 0 && bytes > phonePacketBytes) break;
      w.add(one);
      _memory.remember(entry.bookId);
      count++;
    }
    w.flag(false);
    return (bytes: _seal(w), count: count);
  }

  Uint8List readiness(Map<String, Object?> value) => _seal(
    _open(PhonePacketKind.readiness)
      ..flag(value['network'] == true)
      ..flag(value['syncAllowed'] == true)
      ..flag(value['backgroundEnabled'] == true)
      ..flag(value['engine'] == 'background')
      ..text('${value['pluginVersion']}')
      ..text('${value['appVersion']}'),
  );

  Uint8List alive() => _seal(_open(PhonePacketKind.alive));

  Uint8List farewell() => _seal(_open(PhonePacketKind.farewell));
}

class PhoneDecoder {
  PhoneDecoder(this.room, this.selfId);

  final String room;
  final String selfId;
  _Memory? _memory;

  String senderId = '';
  String senderName = '';

  /// האם התקבלה פתיחה, כלומר יש זיכרון שאפשר לפענח לפיו.
  bool get started => _memory != null;

  /// null = המנה אינה של הקוד הזה, או שחסרה מנה לפניה.
  PhonePacket? decode(List<int> bytes) {
    if (bytes.length <= phoneTagBytes) return null;
    final body = bytes.sublist(0, bytes.length - phoneTagBytes);
    final r = _BitReader(body);
    final kindIndex = r.bits(3);
    if (kindIndex >= PhonePacketKind.values.length) return null;
    final kind = PhonePacketKind.values[kindIndex];
    final fresh = kind == PhonePacketKind.hello;
    final memory = fresh ? _Memory() : _memory;
    if (memory == null) return null;

    final expected = _tag(room, memory.counter, body);
    var diff = 0;
    for (var i = 0; i < phoneTagBytes; i++) {
      diff |= expected[i] ^ bytes[body.length + i];
    }
    if (diff != 0) return null;
    memory.counter++;

    final packet = PhonePacket(kind);
    try {
      switch (kind) {
        case PhonePacketKind.hello:
          if (r.bits(3) != _version) return null;
          packet.wantsHello = r.flag();
          packet.sentAtMs = memory.baseMs = r.bits(48);
          senderId = r.text();
          senderName = r.text();
          if (senderId.isEmpty) return null;
          _memory = memory;
        case PhonePacketKind.location:
          packet.location = _location(r, memory);
        case PhonePacketKind.desk:
          packet.entries = _desk(r, memory);
        case PhonePacketKind.readiness:
          packet.readiness = {
            'network': r.flag(),
            'syncAllowed': r.flag(),
            'backgroundEnabled': r.flag(),
            'engine': r.flag() ? 'background' : 'foreground',
            'pluginVersion': r.text(),
            'appVersion': r.text(),
          };
        case PhonePacketKind.alive:
        case PhonePacketKind.farewell:
          break;
      }
    } on RangeError {
      return null;
    }
    return packet;
  }

  String _book(_BitReader r, _Memory memory) {
    final book = r.flag() ? memory.books[r.bits(6)] : r.text();
    memory.remember(book);
    return book;
  }

  SyncLocation _location(_BitReader r, _Memory memory) {
    final book = _book(r, memory);
    final index = (memory.index[book] ?? 0) + r.signed();
    memory.index[book] = index;
    final before = memory.book == book ? memory.ref : book;
    String? ref;
    if (r.flag()) {
      final same = r.number();
      ref = String.fromCharCodes(before.runes.take(same)) + r.text();
    }
    memory
      ..ref = ref ?? book
      ..book = book;
    return SyncLocation(bookId: book, index: index, ref: ref);
  }

  List<DeskEntry> _desk(_BitReader r, _Memory memory) {
    final entries = <DeskEntry>[];
    while (r.flag()) {
      final book = _book(r, memory);
      final open = r.flag();
      final index = r.number();
      final stamp = memory.baseMs + r.signed();
      final by = switch (r.bits(2)) {
        0 => senderId,
        1 => selfId,
        _ => r.text(),
      };
      entries.add(
        DeskEntry(bookId: book, open: open, index: index, stamp: stamp, by: by),
      );
    }
    return entries;
  }
}
