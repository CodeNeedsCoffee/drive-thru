import 'package:flutter/foundation.dart';
import 'package:googleapis/drive/v3.dart' as drive;

import 'auth.dart';
import 'drive_service.dart';

enum TaskState { queued, running, done, failed, cancelled, skipped }

class DownloadTask {
  DownloadTask(this.file, this.rel, this.destDir);

  final drive.File file;
  final String rel;
  final String destDir;
  TaskState state = TaskState.queued;
  int received = 0;
  int? total;
  String? message; // saved path, or the error

  String get label => rel.isEmpty ? (file.name ?? '') : '$rel/${file.name}';
  double? get fraction =>
      total == null || total == 0 ? null : (received / total!).clamp(0, 1).toDouble();
}

/// A one-at-a-time download queue the UI listens to.
class DownloadManager extends ChangeNotifier {
  DownloadManager(this.service);

  final DriveService service;
  final List<DownloadTask> tasks = [];
  String? scanning; // folder being listed while expanding a selection
  bool _running = false;
  bool _cancelAll = false;

  bool get busy => _running || scanning != null;
  String? lastFolder; // where the latest batch was saved
  DownloadTask? get current =>
      tasks.where((t) => t.state == TaskState.running).firstOrNull;
  int get finishedCount => tasks
      .where((t) => t.state != TaskState.queued && t.state != TaskState.running)
      .length;
  int get doneCount => tasks.where((t) => t.state == TaskState.done).length;
  int get failedCount => tasks.where((t) => t.state == TaskState.failed).length;

  Future<void> enqueue(List<drive.File> selection, String destDir) async {
    if (!busy) tasks.clear(); // a new batch starts with a clean list
    _cancelAll = false;
    lastFolder = destDir;
    scanning = '';
    notifyListeners();
    try {
      final files = await service.expand(selection, onScan: (f) {
        scanning = f;
        notifyListeners();
      });
      for (final (f, rel) in files) {
        final t = DownloadTask(f, rel, destDir);
        if (isUnsupportedNative(f)) {
          t.state = TaskState.skipped;
          t.message = 'This Google file type cannot be downloaded';
        }
        tasks.add(t);
      }
    } finally {
      scanning = null;
      notifyListeners();
    }
    _run();
  }

  void cancelAll() {
    _cancelAll = true;
    for (final t in tasks.where((t) => t.state == TaskState.queued)) {
      t.state = TaskState.cancelled;
    }
    notifyListeners();
  }

  void retryFailed() {
    for (final t in tasks.where((t) => t.state == TaskState.failed)) {
      t
        ..state = TaskState.queued
        ..received = 0
        ..message = null;
    }
    _cancelAll = false;
    notifyListeners();
    _run();
  }

  void clearFinished() {
    tasks.removeWhere((t) => t.state != TaskState.queued && t.state != TaskState.running);
    notifyListeners();
  }

  Future<void> _run() async {
    if (_running) return;
    _running = true;
    try {
      while (true) {
        final next = tasks.where((t) => t.state == TaskState.queued).firstOrNull;
        if (next == null || _cancelAll) break;
        next.state = TaskState.running;
        notifyListeners();
        var lastNotify = DateTime.now();
        try {
          next.message = await service.download(
            next.file,
            next.destDir,
            next.rel,
            cancelled: () => _cancelAll,
            onBytes: (r, total) {
              next
                ..received = r
                ..total = total;
              final now = DateTime.now();
              if (now.difference(lastNotify).inMilliseconds > 100) {
                lastNotify = now;
                notifyListeners();
              }
            },
          );
          next.state = TaskState.done;
        } on DownloadCancelled {
          next.state = TaskState.cancelled;
        } catch (e) {
          next
            ..state = TaskState.failed
            ..message = _describe(e);
        }
        notifyListeners();
      }
    } finally {
      _running = false;
      notifyListeners();
    }
  }

  static String _describe(Object e) {
    if (AuthStore.isSignInRejected(e)) {
      return 'Google asked to sign in again. Sign out (top right), sign in, then click Try again.';
    }
    if (e is drive.DetailedApiRequestError) {
      if (e.status == 403 && (e.message ?? '').contains('export')) {
        return 'Too large for Google to export (10 MB limit)';
      }
      return e.message ?? 'Drive error ${e.status}';
    }
    return e.toString();
  }
}
