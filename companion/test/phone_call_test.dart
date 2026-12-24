@TestOn('windows')
library;

import 'dart:io';

import 'package:chavruta_companion/phone_bridge.dart';
import 'package:chavruta_companion/phone_link.dart';
import 'package:chavruta_companion/protocol.dart';
import 'package:chavruta_companion/sync_hub.dart';
import 'package:test/test.dart';

import 'support/fake_transport.dart';
import 'support/temp_config.dart';

/// שני מתאמים, הגשר האמיתי, המודם האמיתי ומקודד הדיבור של הטלפון; רק
/// הטלפון עצמו והקו מדומים. בזמן אמת, ולכן כחצי דקה.
void main() {
  final exe = File('../dist/phone/ChavrutaPhoneBridge.exe');

  test(
    'סנכרון מלא בשיחה מדומה',
    () async {
      final servers = [
        for (var i = 0; i < 2; i++)
          await ServerSocket.bind(InternetAddress.loopbackIPv4, 0),
      ];
      final process = await Process.start(exe.path, [
        '--simulate',
        for (final server in servers) ...['${server.port}', 'token'],
      ]);
      final hubs = <SyncHub>[];
      final temps = <TempConfig>[];
      for (var i = 0; i < 2; i++) {
        final temp = await TempConfig.create();
        temps.add(temp);
        final config = temp.config(roomCode: 'חדר').withId('$i' * 16);
        hubs.add(
          SyncHub(
            config: config,
            transport: FakeTransport(),
            phone: PhoneLink(
              roomCodeProvider: () => config.roomCode,
              deviceId: config.deviceId,
              startBridge: () => acceptPhoneBridge(servers[i], 'token'),
            ),
          ),
        );
        await hubs[i].start();
        await hubs[i].setUsePhone(true);
      }
      addTearDown(() async {
        for (final hub in hubs) {
          await hub.dispose();
        }
        process.kill();
        for (final temp in temps) {
          await temp.delete();
        }
      });

      final watch = Stopwatch()..start();
      Future<double> until(String what, bool Function() done) async {
        final from = watch.elapsedMilliseconds;
        while (!done()) {
          if (watch.elapsedMilliseconds - from > 30000) fail('לא קרה: $what');
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
        final seconds = (watch.elapsedMilliseconds - from) / 1000;
        printOnFailure('$what: $seconds');
        stdout.writeln('$what: ${seconds.toStringAsFixed(1)} שניות');
        return seconds;
      }

      final a = hubs[0], b = hubs[1];
      await until('הטלפון מוכן', () => a.phone!.state == 'ready' && b.phone!.state == 'ready');
      a.phone!.dial('0000');
      await until('צלצול', () => b.phone!.state == 'ringing');
      b.phone!.useCall();
      await until('החברותא מחוברת בשני הצדדים', () =>
          (a.snapshot()['peers'] as List).isNotEmpty && (b.snapshot()['peers'] as List).isNotEmpty);

      int? remote(SyncHub hub) => ((hub.snapshot()['remote'] as Map?)?['location'] as Map?)?['index'] as int?;
      await a.publishLocal(const SyncLocation(bookId: 'ברכות', index: 10, ref: 'ברכות ב א'));
      await until('ספר ומקום ראשונים', () => remote(b) == 10);
      await Future<void>.delayed(const Duration(seconds: 8));
      final times = <double>[];
      for (var i = 11; i < 15; i++) {
        await a.publishLocal(SyncLocation(bookId: 'ברכות', index: i, ref: 'ברכות ב $i'));
        times.add(await until('מעבר דף', () => remote(b) == i));
        await Future<void>.delayed(const Duration(milliseconds: 1500));
      }
      expect(times.reduce((x, y) => x + y) / times.length, lessThan(3));

      // דפדוף מהיר: רק המקום האחרון חשוב.
      for (var i = 20; i <= 40; i++) {
        await b.publishLocal(SyncLocation(bookId: 'שבת', index: i, ref: 'שבת ג $i'));
      }
      await until('סוף דפדוף מהיר, בכיוון ההפוך', () => remote(a) == 40);
      await b.publishLocalDesk(const []);
      await b.publishLocalDesk(const [DeskEntry(bookId: 'שבת', stamp: 0, by: '', index: 40)]);
      await until('ספר חדש בשולחן', () => a.deskPlan().open.length == 1);
      a.phone!.hangUp();
      await until('סיום השיחה', () => (b.snapshot()['peers'] as List).isEmpty);
    },
    skip: exe.existsSync() ? false : 'גשר הטלפון לא נבנה (phone_bridge/build.ps1)',
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
