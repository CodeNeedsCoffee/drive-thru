import 'package:drive_thru/drive_link.dart';
import 'package:flutter_test/flutter_test.dart';

const id = '1AbCdEfGhIjKlMnOpQrStUvWxYz_0123';

void main() {
  test('reads every common link shape', () {
    final links = {
      'https://drive.google.com/file/d/$id/view?usp=sharing': const DriveLink(id),
      'https://drive.google.com/file/d/$id/view?usp=drive_link&resourcekey=0-abc':
          const DriveLink(id, resourceKey: '0-abc'),
      'https://drive.google.com/drive/folders/$id?usp=sharing': const DriveLink(id),
      'https://drive.google.com/drive/u/0/folders/$id': const DriveLink(id),
      'https://drive.google.com/open?id=$id': const DriveLink(id),
      'https://drive.google.com/uc?export=download&id=$id': const DriveLink(id),
      'https://docs.google.com/document/d/$id/edit?usp=sharing': const DriveLink(id),
      'https://docs.google.com/spreadsheets/d/$id/edit#gid=0': const DriveLink(id),
      'https://docs.google.com/presentation/d/$id/edit': const DriveLink(id),
      'https://docs.google.com/drawings/d/$id/edit': const DriveLink(id),
      'https://drive.usercontent.google.com/download?id=$id&export=download': const DriveLink(id),
      'drive.google.com/file/d/$id/view': const DriveLink(id),
      '  https://drive.google.com/file/d/$id/view  ': const DriveLink(id),
    };
    links.forEach((link, want) => expect(parseDriveLink(link), want, reason: link));
  });

  test('turns away anything else', () {
    for (final text in [
      '',
      'hello there',
      'https://example.com/file/d/$id/view',
      'https://drive.google.com/drive/my-drive',
      'https://drive.google.com/file/d/short/view',
      'https://evil.com/?x=drive.google.com/file/d/$id',
      'https://drive.google.com.evil.com/file/d/$id/view',
    ]) {
      expect(parseDriveLink(text), isNull, reason: text);
    }
  });
}
