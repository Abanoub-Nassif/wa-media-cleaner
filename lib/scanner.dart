import 'dart:io';
import 'dart:isolate';
import 'package:crypto/crypto.dart';
import 'package:convert/convert.dart' show AccumulatorSink;

const kImage = 0, kVideo = 1, kAudio = 2, kOther = 3;

class Item {
  final String path;
  final int size;
  final int modMs;
  final int kind;
  final bool voice;
  Item(this.path, this.size, this.modMs, this.kind, this.voice);
  String get name => path.split('/').last;
  String get folder {
    final parts = path.split('/');
    return parts.length > 1 ? parts[parts.length - 2] : '';
  }
}

class ScanResult {
  final List<Item> dups;
  final List<Item> bigVideos;
  final List<Item> oldVoice;
  final int totalFiles;
  final int totalBytes;
  final List<String> roots;
  ScanResult(this.dups, this.bigVideos, this.oldVoice, this.totalFiles,
      this.totalBytes, this.roots);
  int sum(List<Item> l) => l.fold(0, (a, b) => a + b.size);
}

const _bases = ['/storage/emulated/0', '/sdcard'];
const _rels = [
  'Android/media/com.whatsapp/WhatsApp/Media',
  'WhatsApp/Media',
  'Android/media/com.whatsapp.w4b/WhatsApp Business/Media',
  'WhatsApp Business/Media',
];

List<String> findRoots() {
  final out = <String>[];
  final seen = <String>{};
  for (final b in _bases) {
    for (final r in _rels) {
      final p = '$b/$r';
      try {
        final d = Directory(p);
        if (d.existsSync()) {
          final real = d.resolveSymbolicLinksSync();
          if (seen.add(real)) out.add(p);
        }
      } catch (_) {}
    }
  }
  return out;
}

Future<ScanResult> scan() {
  final roots = findRoots();
  return Isolate.run(() => _scan(roots));
}

int _kindOf(String name) {
  final i = name.lastIndexOf('.');
  final e = i < 0 ? '' : name.substring(i + 1).toLowerCase();
  if (const ['jpg', 'jpeg', 'png', 'webp', 'gif'].contains(e)) return kImage;
  if (const ['mp4', '3gp', 'mkv', 'mov', 'webm', 'avi'].contains(e)) {
    return kVideo;
  }
  if (const ['opus', 'm4a', 'aac', 'mp3', 'ogg', 'amr', 'wav'].contains(e)) {
    return kAudio;
  }
  return kOther;
}

void _walk(Directory d, List<Item> out) {
  List<FileSystemEntity> list;
  try {
    list = d.listSync(followLinks: false);
  } catch (_) {
    return;
  }
  for (final e in list) {
    final name = e.path.split('/').last;
    if (name.startsWith('.')) continue;
    try {
      if (e is Directory) {
        _walk(e, out);
      } else if (e is File) {
        final st = e.statSync();
        final low = e.path.toLowerCase();
        out.add(Item(e.path, st.size, st.modified.millisecondsSinceEpoch,
            _kindOf(name), low.contains('voice notes')));
      }
    } catch (_) {}
  }
}

String? _hash(String path) {
  try {
    final sink = AccumulatorSink<Digest>();
    final input = md5.startChunkedConversion(sink);
    final raf = File(path).openSync();
    try {
      while (true) {
        final b = raf.readSync(1 << 20);
        if (b.isEmpty) break;
        input.add(b);
      }
    } finally {
      raf.closeSync();
    }
    input.close();
    return sink.events.single.toString();
  } catch (_) {
    return null;
  }
}

const bigVideoBytes = 30 * 1024 * 1024;
const oldVoiceDays = 30;

ScanResult _scan(List<String> roots) {
  final all = <Item>[];
  for (final r in roots) {
    _walk(Directory(r), all);
  }
  final total = all.fold<int>(0, (a, b) => a + b.size);

  final bySize = <int, List<Item>>{};
  for (final i in all) {
    if (i.size < 2048) continue;
    (bySize[i.size] ??= []).add(i);
  }
  final dups = <Item>[];
  for (final g in bySize.values) {
    if (g.length < 2) continue;
    final byHash = <String, List<Item>>{};
    for (final i in g) {
      final h = _hash(i.path);
      if (h != null) (byHash[h] ??= []).add(i);
    }
    for (final hg in byHash.values) {
      if (hg.length < 2) continue;
      hg.sort((a, b) => a.modMs.compareTo(b.modMs));
      dups.addAll(hg.skip(1));
    }
  }
  dups.sort((a, b) => b.size.compareTo(a.size));

  final dupPaths = dups.map((e) => e.path).toSet();
  final big = all
      .where((i) =>
          i.kind == kVideo && i.size >= bigVideoBytes && !dupPaths.contains(i.path))
      .toList()
    ..sort((a, b) => b.size.compareTo(a.size));

  final cutoff = DateTime.now()
      .subtract(const Duration(days: oldVoiceDays))
      .millisecondsSinceEpoch;
  final voice = all
      .where((i) => i.voice && i.modMs < cutoff && !dupPaths.contains(i.path))
      .toList()
    ..sort((a, b) => a.modMs.compareTo(b.modMs));

  return ScanResult(dups, big, voice, all.length, total, roots);
}
ScanResult scanSync(List<String> r) => _scan(r);
