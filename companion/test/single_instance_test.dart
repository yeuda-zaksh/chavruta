import 'dart:io';

import 'package:chavruta_companion/single_instance.dart';
import 'package:test/test.dart';

void main() {
  test('PERF-17: המופע השני על אותה תיקייה נדחה עד לשחרור הראשון', () async {
    final dir = await Directory.systemTemp.createTemp('chavruta_lock');
    try {
      final first = await SingleInstance.acquire(dir);
      expect(first, isNotNull);
      final second = await SingleInstance.acquire(dir);
      expect(second, isNull, reason: 'נעילה בלעדית אחת לתיקייה');
      await first!.release();
      final third = await SingleInstance.acquire(dir);
      expect(third, isNotNull, reason: 'אחרי שחרור אפשר לתפוס שוב');
      await third!.release();
    } finally {
      await dir.delete(recursive: true);
    }
  });
}
