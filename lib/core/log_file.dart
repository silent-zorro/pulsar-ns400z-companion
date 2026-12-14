import 'dart:async';
import 'dart:io';

/// Keeps the connection log on disk, one file per day for a week, so a
/// ride can be studied afterwards even if the app was closed or killed.
///
/// Files: `<app files>/logs/YYYY-MM-DD.log`.
class LogFile {
  static const keepDays = 7;

  Directory? _dir;
  final List<String> _pending = [];
  Timer? _flushTimer;

  Future<void> open(String? filesDir) async {
    if (filesDir == null) return; // tests / non-Android
    try {
      final d = Directory('$filesDir/logs');
      await d.create(recursive: true);
      _dir = d;
      await _prune();
      await _flush();
    } catch (_) {
      _dir = null;
    }
  }

  static String _day(DateTime t) =>
      '${t.year}-${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')}';

  /// Buffered; written at most once a second so it never slows the app.
  void add(String line) {
    _pending.add(line);
    if (_pending.length > 2000) _pending.removeRange(0, _pending.length - 2000);
    _flushTimer ??= Timer(const Duration(seconds: 1), () {
      _flushTimer = null;
      unawaited(_flush());
    });
  }

  Future<void> _flush() async {
    final d = _dir;
    if (d == null || _pending.isEmpty) return;
    final lines = List.of(_pending);
    _pending.clear();
    try {
      await File('${d.path}/${_day(DateTime.now())}.log')
          .writeAsString('${lines.join('\n')}\n', mode: FileMode.append, flush: true);
    } catch (_) {}
  }

  /// The last [maxLines] lines of today's file, oldest first.
  Future<List<String>> tail(int maxLines) async {
    final d = _dir;
    if (d == null) return [];
    try {
      final f = File('${d.path}/${_day(DateTime.now())}.log');
      if (!await f.exists()) return [];
      final lines = (await f.readAsLines()).where((l) => l.isNotEmpty).toList();
      return lines.length > maxLines ? lines.sublist(lines.length - maxLines) : lines;
    } catch (_) {
      return [];
    }
  }

  Future<void> _prune() async {
    final d = _dir;
    if (d == null) return;
    final cutoff = DateTime.now().subtract(const Duration(days: keepDays));
    await for (final e in d.list()) {
      if (e is File && (await e.lastModified()).isBefore(cutoff)) {
        try {
          await e.delete();
        } catch (_) {}
      }
    }
  }
}
