import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wa_media_cleaner/main.dart';
import 'package:wa_media_cleaner/scanner.dart';

Future<void> loadFonts() async {
  final f = FontLoader('Tajawal');
  for (final n in ['Regular', 'Medium', 'Bold']) {
    f.addFont(File('assets/fonts/Tajawal-$n.ttf').readAsBytes().then((b) => b.buffer.asByteData()));
  }
  await f.load();
  final m = FontLoader('MaterialIcons');
  m.addFont(File(Platform.environment['MI_FONT']!).readAsBytes().then((b) => b.buffer.asByteData()));
  await m.load();
}

void main() {
  testWidgets('shots', (t) async {
    await t.runAsync(loadFonts);
    t.view.physicalSize = const Size(1080, 2160);
    t.view.devicePixelRatio = 3;
    final now = DateTime.now().millisecondsSinceEpoch;
    const day = 86400000;
    final dups = [
      for (var i = 0; i < 4; i++)
        Item('/tmp/demo/i$i.jpg', 2400000 + i * 300000, now - 20 * day, kImage, false, 'wa')
          ..keeperPath = '/x/WhatsApp Images/a.jpg'
          ..keeperSize = 1
          ..keeperMs = now - 90 * day,
    ];
    final big = [Item('/x/WhatsApp Video/v.mp4', 210000000, now - 40 * day, kVideo, false, 'wa'), Item('/x/WhatsApp Video/w.mp4', 96000000, now - 100 * day, kVideo, false, 'wa')];
    final voice = [Item('/x/WhatsApp Voice Notes/a.opus', 180000, now - 200 * day, kAudio, true, 'wa')];
    final res = ScanResult(dups, big, voice, 1234, 3200000000, ['/x'], [...dups, ...big, ...voice, Item('/x/WhatsApp Documents/r.pdf', 5400000, now - 400 * day, kOther, false, 'wa')]);
    await t.pumpWidget(RepaintBoundary(key: const ValueKey('rb'), child: App(home: Home(demo: res))));
    await t.pumpAndSettle();
    await expectLater(find.byKey(const ValueKey('rb')), matchesGoldenFile('../shots/home.png'));
    await t.tap(find.text('ملفات مكررة'));
    await t.pumpAndSettle();
    for (var k = 0; k < 4; k++) {
      await t.runAsync(() => Future.delayed(const Duration(milliseconds: 300)));
      await t.pump();
    }
    await t.pumpAndSettle();
    await t.tap(find.byType(Checkbox).first);
    await t.tap(find.byType(Checkbox).at(1));
    await t.pumpAndSettle();
    await expectLater(find.byKey(const ValueKey('rb')), matchesGoldenFile('../shots/review.png'));
    await t.tap(find.byIcon(Icons.arrow_forward_rounded));
    await t.pumpAndSettle();
    await t.ensureVisible(find.text('تصفح كل الملفات'));
    await t.pumpAndSettle();
    await t.tap(find.text('تصفح كل الملفات'));
    await t.pumpAndSettle();
    for (var k = 0; k < 4; k++) {
      await t.runAsync(() => Future.delayed(const Duration(milliseconds: 300)));
      await t.pump();
    }
    await t.tap(find.byType(Checkbox).at(2));
    await t.pumpAndSettle();
    await expectLater(find.byKey(const ValueKey('rb')), matchesGoldenFile('../shots/browse.png'));
    await t.tap(find.text('فيديو'));
    await t.pumpAndSettle();
    await expectLater(find.byKey(const ValueKey('rb')), matchesGoldenFile('../shots/browse_video.png'));
  });
}
