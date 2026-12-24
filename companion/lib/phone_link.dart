import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'phone_bridge.dart';
import 'phone_codec.dart';
import 'protocol.dart';

/// מצב הטלפון כפי שהתוסף מציג אותו. רוב הערכים מגיעים מהגשר כמות שהם.
const Set<String> phoneStates = {
  'off', // לא נבחר חיבור דרך הטלפון
  'starting',
  'missing', // תוכנת הגשר אינה מותקנת
  'developer', // צריך להפעיל "מצב מפתחים" ב-Windows
  'microphone', // Windows לא אישר גישה למיקרופון, שדרכו נקלט השמע מהטלפון
  'nophone', // אין טלפון מחובר בבלוטות'
  'busy', // תוכנה אחרת מחזיקה בטלפון
  'failed', // Windows סירב לרשום את תוכנת הגשר
  'unreachable', // הטלפון מותאם למחשב, אבל אינו עונה
  'ready',
  'ringing', // שיחה נכנסת שעוד לא נענתה
  'othercall', // שיחה פעילה שלא הוקצתה לסנכרון
  'dialing',
  'incall',
};

/// הסנכרון דרך שיחת טלפון: מקביל ל-`LanTransport`, על קישור איטי.
///
/// ברשת המרכז משדר הכול שוב ושוב, כי הודעה עלולה ללכת לאיבוד. כאן הגשר
/// מאשר כל מנה, ולכן נשלח רק מה שהשתנה: המקום האחרון בלבד, וספרים
/// שהחברותא עוד לא קיבלה. מנה אחת בדרך בכל רגע, כדי שמעבר דף יידחק
/// לפני כל מה שממתין.
class PhoneLink {
  PhoneLink({
    required this.roomCodeProvider,
    required this.deviceId,
    this.onLog,
    PhoneBridgeStarter? startBridge,
    this.retryDelay = const Duration(seconds: 5),
    DateTime Function()? clock,
  }) : _startBridge = startBridge ?? startPhoneBridge,
       _now = clock ?? DateTime.now;

  final String? Function() roomCodeProvider;
  final String deviceId;
  final void Function(String message)? onLog;
  final Duration retryDelay;
  final PhoneBridgeStarter _startBridge;
  final DateTime Function() _now;

  /// החברותא נשמעת בשיחה (מחדש), וצריך לומר לה הכול מההתחלה.
  void Function()? onPeer;

  /// משהו שהתוסף מציג השתנה.
  void Function()? onChanged;

  /// שתיקה ארוכה מזו נשברת במנת נוכחות קצרה. קצר מ-`peerTimeout`.
  static const Duration aliveAfter = Duration(seconds: 35);

  static const Duration _reopenEvery = Duration(seconds: 10);
  static const Duration _recheckClockEvery = Duration(seconds: 55);

  final _inbound = StreamController<SyncMessage>.broadcast();
  Stream<SyncMessage> get inbound => _inbound.stream;

  bool _enabled = false;
  bool _disposed = false;
  bool get enabled => _enabled;

  PhoneBridge? _bridge;
  Timer? _retry;
  int _run = 0;

  String _state = 'off';
  String get state => _state;
  int _rate = 0;
  int _rejected = 0;
  int? _clockSkewMinutes;
  int? get clockSkewMinutes => _clockSkewMinutes;

  bool _peer = false;
  PhoneEncoder? _encoder;
  PhoneDecoder? _decoder;
  DateTime? _reopenedAt;
  int _sequence = 0;
  Map<String, Object?>? _peerReadiness;

  // מה שממתין לשליחה.
  String? _helloName;
  bool _askHello = false;
  final List<Uint8List> _encoded = [];
  SyncLocation? _location;
  SyncLocation? _sentLocation;
  final Map<String, DeskEntry> _desk = {};
  Map<String, Object?>? _readiness;
  bool _alive = false;

  // מה שהחברותא כבר יודעת.
  final Map<String, int> _knownStamps = {};
  String _knownReadiness = '';
  String _name = '';

  int _sendId = 0;
  bool _inFlight = false;
  DateTime _sentAt = DateTime.fromMillisecondsSinceEpoch(0);

  Map<String, Object?> toJson() => {
    'enabled': _enabled,
    'state': _state,
    'peer': _peer,
    'bitsPerSecond': _rate,
    'rejected': _rejected,
  };

  void setEnabled(bool value) {
    if (value == _enabled || _disposed) return;
    _enabled = value;
    if (value) {
      unawaited(_connect());
    } else {
      _stop();
    }
    onChanged?.call();
  }

  void _stop() {
    _run++;
    _retry?.cancel();
    _bridge?.close();
    _bridge = null;
    _endCall();
    _state = 'off';
  }

  Future<void> _connect() async {
    final run = ++_run;
    _setState('starting');
    try {
      final bridge = await _startBridge();
      if (run != _run) {
        bridge.close();
        return;
      }
      _bridge = bridge;
      bridge.lines.listen(
        (line) {
          if (run == _run) _onLine(line);
        },
        onDone: () {
          if (run == _run) _lost('נסגרה');
        },
      );
    } on PhoneBridgeMissing {
      if (run == _run) _setState('missing');
    } catch (e) {
      if (run == _run) _lost('$e');
    }
  }

  void _lost(String reason) {
    onLog?.call('תוכנת הטלפון אינה מחוברת: $reason');
    _bridge = null;
    _endCall();
    // אלה נשארים על המסך: הגשר יוצא אחריהם, והמשתמש צריך לקרוא ולפעול.
    if (_state != 'developer' && _state != 'failed') _setState('starting');
    _retry?.cancel();
    _retry = Timer(retryDelay, () {
      if (_enabled && _bridge == null) unawaited(_connect());
    });
  }

  void _setState(String value) {
    if (_state == value) return;
    _state = value;
    onChanged?.call();
  }

  void dial(String number) => _bridge?.write('dial $number');

  /// עונה לשיחה נכנסת, או מקצה לסנכרון שיחה שכבר מתנהלת.
  void useCall() => _bridge?.write('use');

  void hangUp() => _bridge?.write('hangup');

  void openDeveloperSettings() => _bridge?.write('developer');

  void _onLine(String line) {
    final space = line.indexOf(' ');
    final verb = space < 0 ? line : line.substring(0, space);
    final rest = space < 0 ? '' : line.substring(space + 1);
    switch (verb) {
      case 'state':
        if (!phoneStates.contains(rest)) return;
        onLog?.call('טלפון: $rest');
        if (rest != 'incall') _endCall();
        _setState(rest);
      case 'peer':
        onLog?.call('נשמע מחשב בצד השני של השיחה');
        _peer = true;
        _decoder = null;
        _restart(ask: false);
        onPeer?.call();
        onChanged?.call();
      case 'rate':
        _rate = int.tryParse(rest) ?? 0;
        onChanged?.call();
      case 'data':
        _receive(base64.decode(rest));
      case 'done':
        final parts = rest.split(' ');
        if (parts.length != 2 || parts[0] != '$_sendId' || !_inFlight) return;
        _inFlight = false;
        if (parts[1] != '1') {
          // לא ידוע אם המנה הגיעה, ולכן ייתכן שהזיכרונות כבר אינם זהים.
          _location ??= _sentLocation;
          _restart(ask: false);
          onPeer?.call();
        }
        _sentLocation = null;
        _pump();
      case 'log':
        onLog?.call('טלפון: $rest');
    }
  }

  void _endCall() {
    final decoder = _decoder;
    if (decoder != null && decoder.started) _emit(SyncMessageType.farewell);
    _peer = false;
    _inFlight = false;
    _rate = 0;
    _rejected = 0;
    _clockSkewMinutes = null;
    _encoder = null;
    _decoder = null;
    _peerReadiness = null;
    _encoded.clear();
    _clearPending();
  }

  void _clearPending() {
    _helloName = null;
    _location = null;
    _sentLocation = null;
    _desk.clear();
    _readiness = null;
    _alive = false;
    _knownStamps.clear();
    _knownReadiness = '';
  }

  /// פותח מחדש את הכיוון היוצא: שוכחים מה שהחברותא יודעת.
  void _restart({required bool ask}) {
    // המקום האחרון עדיין נכון גם אחרי פתיחה מחדש; השאר נשלח שוב מהמרכז.
    final location = _location;
    _clearPending();
    _location = location;
    final room = roomCodeProvider();
    if (room == null || room.isEmpty) {
      _encoder = null;
      _decoder = null;
      return;
    }
    if (_encoder?.room != room) _decoder = null;
    _encoder = PhoneEncoder(room, deviceId);
    _decoder ??= PhoneDecoder(room, deviceId);
    _askHello = ask;
    if (_name.isNotEmpty) _helloName = _name;
  }

  /// הקוד הוחלף. הצד השני אולי דחה כבר את הפתיחה שלנו, או שאנחנו דחינו
  /// את שלו, ולכן מבקשים ממנו לפתוח שוב.
  void roomChanged() {
    _peerReadiness = null;
    _rejected = 0;
    _clockSkewMinutes = null;
    _decoder = null;
    if (_peer) {
      _location = null;
      _restart(ask: true);
    }
  }

  void send(SyncMessage message) {
    _name = message.senderName;
    if (!_peer) return;
    if (_encoder == null) _restart(ask: true);
    if (_encoder == null) return;
    switch (message.type) {
      case SyncMessageType.presence:
        final last = _reopenedAt;
        if (_clockSkewMinutes != null &&
            (last == null || _now().difference(last) > _recheckClockEvery)) {
          // אולי השעון תוקן בינתיים; השעה נשלחת רק בפתיחה.
          _reopenedAt = _now();
          _restart(ask: true);
        }
        if (_openedAs != message.senderName) _helloName = message.senderName;
        if (_now().difference(_sentAt) >= aliveAfter) _alive = true;
      case SyncMessageType.location:
        _location = message.location;
      case SyncMessageType.desk:
        for (final entry in message.entries) {
          if ((_knownStamps[entry.key] ?? -1) >= entry.stamp) continue;
          _desk[entry.key] = entry;
        }
      case SyncMessageType.readiness:
        if (jsonEncode(message.readiness) != _knownReadiness) {
          _readiness = message.readiness;
        }
      case SyncMessageType.farewell:
        // מקודד מיד: רגע אחרי זה הקוד מתחלף.
        _clearPending();
        if (_openedAs != null) _encoded.add(_encoder!.farewell());
    }
    _pump();
  }

  /// השם שבו נפתח הכיוון היוצא, או null כשעוד לא נפתח.
  String? get _openedAs => identical(_openedEncoder, _encoder) ? _openedName : null;
  PhoneEncoder? _openedEncoder;
  String? _openedName;

  void _pump() {
    final bridge = _bridge;
    if (bridge == null || !_peer || _inFlight) return;
    final bytes = _next();
    if (bytes == null) return;
    _inFlight = true;
    _sentAt = _now();
    bridge.write('send ${++_sendId} ${base64.encode(bytes)}');
  }

  Uint8List? _next() {
    if (_encoded.isNotEmpty) return _encoded.removeAt(0);
    final encoder = _encoder;
    if (encoder == null) return null;

    final name = _helloName;
    if (name != null) {
      _helloName = null;
      _openedEncoder = encoder;
      _openedName = name;
      final ask = _askHello;
      _askHello = false;
      return encoder.hello(
        name,
        _now().millisecondsSinceEpoch,
        wantsHello: ask,
      );
    }
    // בלי פתיחה תקינה מהחברותא (קוד אחר, למשל) אין טעם לשלוח עוד.
    if (_openedAs == null || !(_decoder?.started ?? false)) return null;

    final location = _location;
    if (location != null) {
      _location = null;
      _sentLocation = location;
      return encoder.location(location);
    }
    if (_desk.isNotEmpty) {
      final waiting = _desk.values.toList();
      final packet = encoder.desk(waiting, _decoder!.senderId);
      for (final entry in waiting.take(packet.count)) {
        _desk.remove(entry.key);
        _knownStamps[entry.key] = entry.stamp;
      }
      return packet.bytes;
    }
    final readiness = _readiness;
    if (readiness != null) {
      _readiness = null;
      _knownReadiness = jsonEncode(readiness);
      return encoder.readiness(readiness);
    }
    if (_alive) {
      _alive = false;
      return encoder.alive();
    }
    return null;
  }

  void _receive(Uint8List bytes) {
    final decoder = _decoder;
    if (decoder == null) return;
    final wasStarted = decoder.started;
    final packet = decoder.decode(bytes);
    if (packet == null) {
      _rejected++;
      final last = _reopenedAt;
      if (wasStarted &&
          (last == null || _now().difference(last) > _reopenEvery)) {
        // חסרה מנה: מבקשים מהחברותא לפתוח מחדש.
        _reopenedAt = _now();
        onLog?.call('מנה מהטלפון אינה מתאימה — פותח מחדש');
        _restart(ask: true);
        onPeer?.call();
      }
      onChanged?.call();
      return;
    }
    if (packet.kind == PhonePacketKind.hello) {
      final skew = _now().millisecondsSinceEpoch - packet.sentAtMs;
      _clockSkewMinutes = skew.abs() > freshnessWindow.inMilliseconds
          ? (skew / Duration.millisecondsPerMinute).round()
          : null;
    }
    // כמו ברשת: שעון רחוק פוסל הכול, כי חותמות השולחן נשענות עליו.
    if (_clockSkewMinutes != null) {
      onChanged?.call();
      return;
    }
    _rejected = 0;
    if (packet.wantsHello) {
      _restart(ask: false);
      onPeer?.call();
    }
    switch (packet.kind) {
      case PhonePacketKind.hello:
        _emit(SyncMessageType.presence);
      case PhonePacketKind.location:
        _emit(SyncMessageType.location, location: packet.location);
      case PhonePacketKind.desk:
        for (final entry in packet.entries) {
          _knownStamps[entry.key] = entry.stamp;
        }
        _emit(SyncMessageType.desk, entries: packet.entries);
      case PhonePacketKind.readiness:
        _peerReadiness = packet.readiness;
        _emit(SyncMessageType.readiness, readiness: _peerReadiness);
      case PhonePacketKind.alive:
        _emit(SyncMessageType.presence);
        // המוכנות נשלחת רק כשהיא משתנה, אז נוכחות מאשררת אותה.
        if (_peerReadiness != null) {
          _emit(SyncMessageType.readiness, readiness: _peerReadiness);
        }
      case PhonePacketKind.farewell:
        _peerReadiness = null;
        _emit(SyncMessageType.farewell);
    }
    _pump();
  }

  /// בונה את ההודעה המלאה שהמרכז מכיר. השעה והמספר נקבעים כאן: הגשר כבר
  /// שמר על הסדר, ואין צורך לשלם עליהם בשיחה.
  void _emit(
    SyncMessageType type, {
    SyncLocation? location,
    List<DeskEntry> entries = const [],
    Map<String, Object?>? readiness,
  }) {
    final decoder = _decoder;
    if (decoder == null || _inbound.isClosed) return;
    _inbound.add(
      SyncMessage(
        type: type,
        roomHash: SyncMessage.hashRoomCode(decoder.room),
        senderId: decoder.senderId,
        senderName: decoder.senderName,
        timestampMs: _now().millisecondsSinceEpoch,
        sequence: ++_sequence,
        location: location,
        entries: entries,
        readiness: readiness,
      ),
    );
  }

  Future<void> dispose() async {
    _disposed = true;
    _enabled = false;
    _stop();
    await _inbound.close();
  }
}
