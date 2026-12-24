import 'package:chavruta_companion/phone_codec.dart';
import 'package:chavruta_companion/protocol.dart';
import 'package:test/test.dart';

const a = 'aabbccdd11223344', b = '99887766554433ff';
const now = 1782300000000;

void main() {
  late PhoneEncoder encoder;
  late PhoneDecoder decoder;

  setUp(() {
    encoder = PhoneEncoder('דף יומי', a);
    decoder = PhoneDecoder('דף יומי', b);
    expect(decoder.decode(encoder.hello('מחשב', now)), isNotNull);
  });

  SyncLocation pass(SyncLocation location) =>
      decoder.decode(encoder.location(location))!.location!;

  test('הפתיחה מעבירה זהות, שם ושעה', () {
    final packet = decoder.decode(
      encoder.hello('DESKTOP-7 של "יוסי"', now + 5, wantsHello: true),
    )!;
    expect(packet.wantsHello, isTrue);
    expect(packet.sentAtMs, now + 5);
    expect(decoder.senderId, a);
    expect(decoder.senderName, 'DESKTOP-7 של "יוסי"');
  });

  test('מעבר דף הוא לכל היותר עשרה בתים, ובלי חתימה שישה', () {
    pass(const SyncLocation(bookId: 'ברכות', index: 120, ref: 'ברכות ב א'));
    final bytes = encoder.location(
      const SyncLocation(bookId: 'ברכות', index: 131, ref: 'ברכות ב ב'),
    );
    expect(bytes.length, lessThanOrEqualTo(10));
    final location = decoder.decode(bytes)!.location!;
    expect(location.index, 131);
    expect(location.ref, 'ברכות ב ב');
  });

  test('כל מקום חוזר בדיוק כפי שנשלח', () {
    for (final location in const [
      SyncLocation(bookId: 'שולחן ערוך, אורח חיים', index: 0),
      SyncLocation(bookId: 'שולחן ערוך, אורח חיים', index: 9000000, ref: 'סי\' א'),
      SyncLocation(bookId: 'שו״ת 😀 בְּרֵאשִׁית', index: 7, ref: 'x\u0000y'),
      SyncLocation(bookId: 'שולחן ערוך, אורח חיים', index: 3, ref: 'סי\' ב'),
      SyncLocation(bookId: 'Book (2)', index: 1, ref: 'Book (2) 1a'),
      SyncLocation(bookId: 'Book (2)', index: 2),
      SyncLocation(bookId: 'Book (2)', index: 2, ref: 'Book'),
    ]) {
      expect(pass(location).toJson(), location.toJson());
    }
    // יותר ספרים ממה שהזיכרון מחזיק, הלוך וחזור.
    for (var i = 0; i < 300; i++) {
      final book = 'ספר ${i * 37 % 90}';
      final at = SyncLocation(bookId: book, index: i * 7919 % 500, ref: '$book $i');
      expect(pass(at).toJson(), at.toJson());
    }
  });

  test('השולחן נחתך למנות, והחותמות נשמרות בדיוק', () {
    final entries = [
      for (var i = 0; i < 20; i++)
        DeskEntry(
          bookId: 'שולחן ערוך חלק $i',
          index: i * 40,
          open: i.isEven,
          stamp: now + (i - 10) * 12345,
          by: i % 3 == 0 ? a : (i % 3 == 1 ? b : 'other'),
        ),
    ];
    final got = <DeskEntry>[];
    while (got.length < entries.length) {
      final packet = encoder.desk(entries.sublist(got.length), b);
      expect(packet.bytes.length, lessThanOrEqualTo(phonePacketBytes));
      got.addAll(decoder.decode(packet.bytes)!.entries);
    }
    expect(got.map((e) => e.toJson()), entries.map((e) => e.toJson()));
  });

  test('מוכנות', () {
    final value = {
      'pluginVersion': '13.0.0',
      'appVersion': '0.9.98.2+99802',
      'network': true,
      'syncAllowed': false,
      'backgroundEnabled': true,
      'engine': 'background',
    };
    final got = decoder.decode(encoder.readiness(value))!.readiness;
    expect(SyncMessage.parseReadiness(got), value);
  });

  test('קוד אחר, מנה חסרה, מנה חוזרת ומנה ששונתה נדחות', () {
    final other = PhoneDecoder('דף אחר', b);
    expect(other.decode(PhoneEncoder('דף יומי', a).hello('מחשב', now)), isNull);
    expect(other.started, isFalse);

    final first = encoder.alive(), second = encoder.alive();
    expect(decoder.decode(second), isNull);
    expect(decoder.decode(first), isNotNull);
    expect(decoder.decode(first), isNull);
    expect(decoder.decode([second[0] ^ 1, ...second.skip(1)]), isNull);
    expect(decoder.decode(second), isNotNull);
    expect(decoder.decode(const []), isNull);
  });
}
