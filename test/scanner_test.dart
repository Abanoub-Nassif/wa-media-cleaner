import 'dart:io';
import 'dart:math';
import 'package:flutter_test/flutter_test.dart';
import 'package:wa_media_cleaner/scanner.dart';

void main() {
  test('scanner finds dups, big videos, old voice; skips hidden and stickers', () {
    final tmp = Directory.systemTemp.createTempSync('wa');
    final r = Random(1);
    List<int> bytes(int n) => List<int>.generate(n, (_) => r.nextInt(256));
    void w(String rel, List<int> b, {DateTime? at}) {
      final f = File('${tmp.path}/$rel')..createSync(recursive: true);
      f.writeAsBytesSync(b);
      if (at != null) f.setLastModifiedSync(at);
    }

    final img = bytes(5000);
    w('WhatsApp Images/a.jpg', img, at: DateTime(2024, 1, 1));
    w('WhatsApp Images/Sent/b.jpg', img, at: DateTime(2025, 1, 1));
    w('WhatsApp Stickers/s1.webp', bytes(4000));
    w('WhatsApp Stickers/s2.webp', List.of(File('${tmp.path}/WhatsApp Stickers/s1.webp').readAsBytesSync()));
    w('.Statuses/x.jpg', img);
    w('WhatsApp Video/v.mp4', List.filled(bigVideoBytes + 10, 7));
    w('WhatsApp Voice Notes/202201/old.opus', bytes(3000), at: DateTime(2022, 1, 1));
    w('WhatsApp Voice Notes/new.opus', bytes(3000));
    final res = scanSync([tmp.path]);
    expect(res.dups.length, 1);
    expect(res.dups.first.name, 'b.jpg');
    expect(res.dups.first.keeperPath!.endsWith('a.jpg'), true);
    expect(res.bigVideos.length, 1);
    expect(res.oldVoice.map((e) => e.name), ['old.opus']);
    tmp.deleteSync(recursive: true);
  });
}
