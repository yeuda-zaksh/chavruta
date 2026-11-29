import 'dart:io';

/// PERF-17: מופע מתאם יחיד לכל תיקיית נתונים.
///
/// נעילה בלעדית על קובץ בתיקיית הנתונים, שמוחזקת כל חיי התהליך. מערכת
/// ההפעלה משחררת אותה גם בקריסה, ולכן אין נעילה "תקועה". נלקחת **לפני**
/// פתיחת ה-UDP והפעלת ה-hub: שני מופעים עם אותו `deviceId` היו משדרים
/// ומנווטים כפול.
class SingleInstance {
  SingleInstance._(this._file);

  final RandomAccessFile _file;

  static const String fileName = 'companion.lock';

  /// מנסה לתפוס את הנעילה. `null` = מופע אחר מחזיק אותה.
  static Future<SingleInstance?> acquire(Directory dir) async {
    await dir.create(recursive: true);
    final file = File('${dir.path}${Platform.pathSeparator}$fileName');
    final handle = await file.open(mode: FileMode.append);
    try {
      await handle.lock(FileLock.exclusive);
    } on FileSystemException {
      await handle.close();
      return null;
    }
    return SingleInstance._(handle);
  }

  Future<void> release() async {
    try {
      await _file.unlock();
    } catch (_) {}
    try {
      await _file.close();
    } catch (_) {}
  }
}
