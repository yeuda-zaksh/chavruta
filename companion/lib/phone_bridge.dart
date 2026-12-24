import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

/// ערוץ אל תוכנת הגשר, ששולטת בטלפון ומעבירה בתים בשיחה.
///
/// שורה לכל הודעה. אל הגשר: `send <מזהה> <base64>`, `dial <מספר>`, `use`,
/// `hangup`, `developer`. ממנו: `state <מצב>`, `peer`, `rate <קצב>`,
/// `data <base64>`, `done <מזהה> <0|1>`, `log <טקסט>`.
abstract class PhoneBridge {
  Stream<String> get lines;
  void write(String line);
  void close();
}

typedef PhoneBridgeStarter = Future<PhoneBridge> Function();

class PhoneBridgeMissing implements Exception {
  const PhoneBridgeMissing();
}

/// התוכנה יושבת בתיקייה משלה, כי Windows רושם את התיקייה כולה כאפליקציה.
String phoneBridgePath() {
  final s = Platform.pathSeparator;
  return '${File(Platform.resolvedExecutable).parent.path}${s}phone${s}ChavrutaPhoneBridge.exe';
}

/// מפעיל את תוכנת הגשר וממתין שתתחבר.
///
/// החיבור הוא דרך loopback ולא דרך stdin: ה-API של השיחות דורש זהות של
/// אפליקציה, ולכן התוכנה מופעלת מחדש דרך Windows ואינה תהליך בן שלנו.
/// האסימון מוודא שמי שהתחבר הוא היא. כשהחיבור נסגר, היא יוצאת.
Future<PhoneBridge> startPhoneBridge({
  String? executable,
  Duration timeout = const Duration(seconds: 40),
}) async {
  final path = executable ?? phoneBridgePath();
  if (!Platform.isWindows || !await File(path).exists()) {
    throw const PhoneBridgeMissing();
  }
  final random = Random.secure();
  final token = [
    for (var i = 0; i < 16; i++)
      random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ].join();
  final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  try {
    await Process.start(path, [
      '${server.port}',
      token,
    ], mode: ProcessStartMode.detached);
    return await acceptPhoneBridge(server, token).timeout(timeout);
  } finally {
    await server.close();
  }
}

Future<PhoneBridge> acceptPhoneBridge(ServerSocket server, String token) {
  final found = Completer<PhoneBridge>();
  server.listen((socket) {
    socket.setOption(SocketOption.tcpNoDelay, true);
    _SocketBridge(socket, (bridge, line) {
      if (line == 'hello $token' && !found.isCompleted) {
        found.complete(bridge);
      } else {
        bridge.close();
      }
    });
  });
  return found.future;
}

class _SocketBridge implements PhoneBridge {
  _SocketBridge(this._socket, void Function(_SocketBridge, String) onHello) {
    var greeted = false;
    _socket
        .cast<List<int>>()
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .listen(
          (line) {
            if (greeted) {
              _lines.add(line);
            } else {
              greeted = true;
              onHello(this, line);
            }
          },
          onError: (Object _) => _lines.close(),
          onDone: _lines.close,
          cancelOnError: true,
        );
    _socket.done.catchError((Object _) {});
  }

  final Socket _socket;

  /// שומר את מה שהגיע עד שמישהו מאזין: המצב הראשון נשלח צמוד להתחברות.
  final StreamController<String> _lines = StreamController<String>();

  @override
  Stream<String> get lines => _lines.stream;

  @override
  void write(String line) {
    try {
      _socket.write('$line\n');
    } catch (_) {
      // הגשר נסגר; סיום הזרם מטפל בזה.
    }
  }

  @override
  void close() => _socket.destroy();
}
