import 'dart:async';
import 'dart:convert';

import 'package:chavruta_companion/phone_bridge.dart';
import 'package:chavruta_companion/phone_link.dart';
import 'package:chavruta_companion/protocol.dart';
import 'package:chavruta_companion/sync_hub.dart';
import 'package:test/test.dart';

import 'support/fake_transport.dart';
import 'support/temp_config.dart';

/// גשר מדומה: מה שנשלח מגיע מיד לצד השני ומאושר.
class FakeBridge implements PhoneBridge {
  final _lines = StreamController<String>();
  final List<String> written = [];
  FakeBridge? other;
  bool lose = false;
  int packets = 0;

  @override
  Stream<String> get lines => _lines.stream;

  void say(String line) {
    if (!_lines.isClosed) _lines.add(line);
  }

  @override
  void write(String line) {
    written.add(line);
    final parts = line.split(' ');
    if (parts[0] != 'send') return;
    packets++;
    final lost = lose;
    lose = false;
    if (!lost) other?.say('data ${parts[2]}');
    say('done ${parts[1]} ${lost ? 0 : 1}');
  }

  @override
  void close() => unawaited(_lines.close());
}

class Side {
  Side(this.hub, this.phone, this.bridge, this.lan, this.temp);

  final SyncHub hub;
  final PhoneLink phone;
  final FakeBridge bridge;
  final FakeTransport lan;
  final TempConfig temp;

  static Future<Side> create(String id, String room, {Duration skew = Duration.zero}) async {
    final temp = await TempConfig.create();
    final base = temp.config(roomCode: room, deviceName: 'מחשב $id');
    final config = base.withId(id);
    final bridge = FakeBridge();
    DateTime clock() => DateTime.now().add(skew);
    final phone = PhoneLink(
      roomCodeProvider: () => config.roomCode,
      deviceId: id,
      startBridge: () async => bridge,
      clock: clock,
    );
    final lan = FakeTransport();
    final hub = SyncHub(config: config, transport: lan, phone: phone, clock: clock);
    await hub.start();
    await hub.setUsePhone(true);
    return Side(hub, phone, bridge, lan, temp);
  }

  List<Map> get peers => (hub.snapshot()['peers'] as List).cast<Map>();
  Map get phoneState => hub.snapshot()['phone'] as Map;

  Future<void> dispose() async {
    await hub.dispose();
    await temp.delete();
  }
}

Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 30));

void main() {
  final sides = <Side>[];

  Future<(Side, Side)> call({
    String roomB = 'חדר',
    Duration skew = Duration.zero,
  }) async {
    final a = await Side.create('aaaaaaaaaaaaaaaa', 'חדר');
    final b = await Side.create('bbbbbbbbbbbbbbbb', roomB, skew: skew);
    sides.addAll([a, b]);
    a.bridge.other = b.bridge;
    b.bridge.other = a.bridge;
    for (final side in [a, b]) {
      side.bridge
        ..say('state incall')
        ..say('peer');
    }
    await settle();
    return (a, b);
  }

  tearDown(() async {
    for (final side in sides) {
      await side.dispose();
    }
    sides.clear();
  });

  test('שני הצדדים מוצאים זה את זה, והמקום עובר במנה אחת', () async {
    final (a, b) = await call();
    expect(a.peers.single['name'], 'מחשב bbbbbbbbbbbbbbbb');
    expect(b.peers.single['name'], 'מחשב aaaaaaaaaaaaaaaa');

    final before = a.bridge.packets;
    await a.hub.publishLocal(
      const SyncLocation(bookId: 'ברכות', index: 12, ref: 'ברכות ב א'),
    );
    await settle();
    expect(a.bridge.packets, before + 1);
    expect((b.hub.snapshot()['remote'] as Map)['location'], {
      'bookId': 'ברכות',
      'index': 12,
      'ref': 'ברכות ב א',
    });
    expect(a.lan.sent.where((m) => m.type == SyncMessageType.location), isEmpty);
  });

  test('ספר שנפתח אחרי תחילת השיחה מגיע לשולחן, ושידור חוזר אינו נשלח', () async {
    final (a, b) = await call();
    await a.hub.publishLocalDesk(const []);
    await a.hub.publishLocalDesk(const [
      DeskEntry(bookId: 'שבת', stamp: 0, by: '', index: 4),
    ]);
    await settle();
    expect(b.hub.deskPlan().open.map((e) => e.bookId), ['שבת']);

    final sent = [a.bridge.packets, b.bridge.packets];
    a.phone.onPeer!();
    b.phone.onPeer!();
    await settle();
    expect([a.bridge.packets, b.bridge.packets], sent);
  });

  test('כשמנה אובדת הכול נפתח מחדש והמקום מגיע', () async {
    final (a, b) = await call();
    a.bridge.lose = true;
    await a.hub.publishLocal(const SyncLocation(bookId: 'שבת', index: 3));
    await settle();
    await a.hub.publishLocal(const SyncLocation(bookId: 'שבת', index: 4));
    await settle();
    final remote = b.hub.snapshot()['remote'] as Map;
    expect((remote['location'] as Map)['index'], 4);
  });

  test('קוד שונה: אין חיבור, ונספרת דחייה; תיקון הקוד מחבר', () async {
    final (a, b) = await call(roomB: 'חדר אחר');
    expect(a.peers, isEmpty);
    expect(a.phoneState['rejected'], greaterThan(0));
    await b.hub.setRoom('חדר');
    await settle();
    expect(a.peers, hasLength(1));
    expect(b.peers, hasLength(1));
  });

  test('שעון רחוק מדווח ואינו מחבר', () async {
    final (a, _) = await call(skew: const Duration(minutes: 30));
    expect(a.peers, isEmpty);
    expect((a.hub.snapshot()['clockSkewMinutes'] as int).abs(), 30);
  });

  test('סוף השיחה מנתק מיד, ושיחה חדשה מחברת שוב', () async {
    final (a, b) = await call();
    a.bridge.say('state ready');
    b.bridge.say('state ready');
    await settle();
    expect(a.peers, isEmpty);
    expect(a.phoneState['state'], 'ready');
    for (final side in [a, b]) {
      side.bridge
        ..say('state incall')
        ..say('peer');
    }
    await settle();
    expect(a.peers, hasLength(1));
    expect(b.peers, hasLength(1));
  });

  test('הודעות מהרשת אינן נקלטות בזמן שנבחר הטלפון', () async {
    final (a, _) = await call();
    await a.lan.deliver(
      SyncMessage(
        type: SyncMessageType.presence,
        roomHash: SyncMessage.hashRoomCode('חדר'),
        senderId: 'cccc',
        senderName: 'רשת',
        timestampMs: DateTime.now().millisecondsSinceEpoch,
        sequence: 1,
      ),
    );
    expect(a.peers, hasLength(1));
    await a.hub.setUsePhone(false);
    expect(a.phoneState['state'], 'off');
    expect(a.hub.snapshot()['peers'], isEmpty);
  });

  test('תוכנת גשר חסרה מדווחת לתוסף', () async {
    final phone = PhoneLink(
      roomCodeProvider: () => 'חדר',
      deviceId: 'a',
      startBridge: () async => throw const PhoneBridgeMissing(),
    )..setEnabled(true);
    await settle();
    expect(phone.state, 'missing');
    await phone.dispose();
  });

  test('המנה הראשונה היא פתיחה, וכולה base64 תקין', () async {
    final (a, _) = await call();
    final first = a.bridge.written.firstWhere((l) => l.startsWith('send '));
    expect(base64.decode(first.split(' ')[2])[0] >> 5, 0);
  });
}
