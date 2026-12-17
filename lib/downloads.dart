import 'package:flutter/foundation.dart';
import 'package:googleapis/drive/v3.dart' as drive;

import 'auth.dart';
import 'drive_service.dart';

enum TaskState { queued, running, done, failed, cancelled, skipped }

class DownloadTask {
  DownloadTask(this.service, this.file, this.rel, this.destDir);

  /// The account this file is downloaded with.
  final DriveService service;
  final drive.File file;
  final String rel;
  final String destDir;
  TaskState state = TaskState.queued;
  int received = 0;
  int? total;
  bool cancelRequested = false;
  String? message; // saved path, or the error

  String get label => rel.isEmpty ? (file.name ?? '') : '$rel/${file.name}';
  double? get fraction =>
      total == null || total == 0 ? null : (received / total!).clamp(0, 1).toDouble();
}

/// The download queue the UI listens to. Up to [parallel] files download at
/// once, and new downloads can be added while others are still going, from
/// any signed-in account.
class DownloadManager extends ChangeNotifier {
  DownloadManager({this.parallel = 3});

  final int parallel;
  final List<DownloadTask> tasks = [];
  String? scanning; // folder being listed while expanding a selection
  int _scans = 0;
  int _active = 0;
  bool _disposed = false;

  bool get busy => _active > 0 || _scans > 0;
  String? lastFolder; // where the latest batch was saved
  List<DownloadTask> get running =>
      tasks.where((t) => t.state == TaskState.running).toList();
  DownloadTask? get current => running.firstOrNull;
  int get finishedCount => tasks
      .where((t) => t.state != TaskState.queued && t.state != TaskState.running)
      .length;
  int get doneCount => tasks.where((t) => t.state == TaskState.done).length;
  int get failedCount => tasks.where((t) => t.state == TaskState.failed).length;

  /// Overall progress, counting part-done files.
  double? get fraction {
    if (tasks.isEmpty) return null;
    final partial = running.fold<double>(0, (sum, t) => sum + (t.fraction ?? 0));
    return (finishedCount + partial) / tasks.length;
  }

  Future<void> enqueue(DriveService service, List<drive.File> selection, String destDir) async {
    if (!busy) tasks.clear(); // a new batch starts with a clean list
    lastFolder = destDir;
    _scans++;
    scanning = '';
    _notify();
    try {
      final files = await service.expand(selection, onScan: (f) {
        scanning = f;
        _notify();
      });
      for (final (f, rel) in files) {
        final t = DownloadTask(service, f, rel, destDir);
        if (isUnsupportedNative(f)) {
          t.state = TaskState.skipped;
          t.message = 'This Google file type cannot be downloaded';
        }
        tasks.add(t);
      }
    } finally {
      _scans--;
      if (_scans == 0) scanning = null;
      _notify();
    }
    _pump();
  }

  /// Stops everything: queued files are dropped, running ones are cut short.
  void cancelAll() {
    for (final t in tasks) {
      if (t.state == TaskState.queued) t.state = TaskState.cancelled;
      if (t.state == TaskState.running) t.cancelRequested = true;
    }
    _notify();
  }

  /// Stops the files of one account (when it signs out).
  void cancelFor(DriveService service) {
    for (final t in tasks.where((t) => t.service == service)) {
      if (t.state == TaskState.queued) t.state = TaskState.cancelled;
      if (t.state == TaskState.running) t.cancelRequested = true;
    }
    _notify();
  }

  void retryFailed() {
    for (final t in tasks.where((t) => t.state == TaskState.failed)) {
      t
        ..state = TaskState.queued
        ..received = 0
        ..cancelRequested = false
        ..message = null;
    }
    _notify();
    _pump();
  }

  void clearFinished() {
    tasks.removeWhere((t) => t.state != TaskState.queued && t.state != TaskState.running);
    _notify();
  }

  /// Starts queued files until [parallel] are running.
  void _pump() {
    while (_active < parallel) {
      final next = tasks.where((t) => t.state == TaskState.queued).firstOrNull;
      if (next == null) break;
      next.state = TaskState.running;
      _active++;
      _download(next).whenComplete(() {
        _active--;
        _notify();
        _pump();
      });
    }
    _notify();
  }

  Future<void> _download(DownloadTask t) async {
    var lastNotify = DateTime.now();
    try {
      t.message = await t.service.download(
        t.file,
        t.destDir,
        t.rel,
        cancelled: () => t.cancelRequested || _disposed,
        onBytes: (r, total) {
          t
            ..received = r
            ..total = total;
          final now = DateTime.now();
          if (now.difference(lastNotify).inMilliseconds > 100) {
            lastNotify = now;
            _notify();
          }
        },
      );
      t.state = TaskState.done;
    } on DownloadCancelled {
      t.state = TaskState.cancelled;
    } catch (e) {
      t
        ..state = TaskState.failed
        ..message = _describe(e);
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true; // running downloads stop at their next chunk
    super.dispose();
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
