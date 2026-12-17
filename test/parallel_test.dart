import 'dart:async';
import 'dart:io';

import 'package:drive_thru/downloads.dart';
import 'package:drive_thru/drive_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:googleapis/drive/v3.dart' as drive;
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

drive.File pdf(String id, String name) =>
    drive.File(id: id, name: name, mimeType: 'application/pdf', size: '4');

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('par'));
  tearDown(() => tmp.deleteSync(recursive: true));

  test('downloads up to 3 files at once, and all of them finish', () async {
    var inFlight = 0, most = 0;
    final client = MockClient((req) async {
      inFlight++;
      most = inFlight > most ? inFlight : most;
      await Future<void>.delayed(const Duration(milliseconds: 80));
      inFlight--;
      return http.Response('DATA', 200, headers: {'content-type': 'application/pdf'});
    });
    final service = DriveService(client);
    final m = DownloadManager();
    await m.enqueue(service, [for (var i = 0; i < 7; i++) pdf('id$i', 'file$i.pdf')], tmp.path);
    while (m.busy) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(most, 3);
    expect(m.doneCount, 7);
    expect(tmp.listSync().length, 7);
  });

  test('a second download can start while the first is still going', () async {
    final gate = Completer<void>();
    final client = MockClient((req) async {
      if (req.url.path.contains('slow')) await gate.future;
      return http.Response('DATA', 200, headers: {'content-type': 'application/pdf'});
    });
    final service = DriveService(client);
    final m = DownloadManager();
    final a = Directory('${tmp.path}/a')..createSync();
    final b = Directory('${tmp.path}/b')..createSync();
    await m.enqueue(service, [pdf('slow', 'big.pdf')], a.path);
    await m.enqueue(service, [pdf('fast', 'small.pdf')], b.path);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(File('${b.path}/small.pdf').existsSync(), isTrue, reason: 'not stuck behind big.pdf');
    expect(m.busy, isTrue);
    gate.complete();
    while (m.busy) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(File('${a.path}/big.pdf').existsSync(), isTrue);
    expect(m.tasks.length, 2);
  });

  test('two files with the same name at once get different names', () async {
    final client = MockClient((req) async {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      return http.Response(req.url.path.split('/').last, 200,
          headers: {'content-type': 'application/pdf'});
    });
    final service = DriveService(client);
    final m = DownloadManager();
    await m.enqueue(service, [pdf('one', 'same.pdf'), pdf('two', 'same.pdf')], tmp.path);
    while (m.busy) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    final names = tmp.listSync().map((e) => e.path.split('/').last).toSet();
    expect(names, {'same.pdf', 'same (1).pdf'});
  });

  test('Stop cancels the running and the queued files', () async {
    final gate = Completer<void>();
    final client = MockClient((req) async {
      await gate.future;
      return http.Response('DATA', 200, headers: {'content-type': 'application/pdf'});
    });
    final service = DriveService(client);
    final m = DownloadManager();
    await m.enqueue(service, [for (var i = 0; i < 5; i++) pdf('id$i', 'f$i.pdf')], tmp.path);
    m.cancelAll();
    gate.complete();
    while (m.busy) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(m.doneCount, 0);
    expect(tmp.listSync(), isEmpty);
  });
}
