import 'dart:async';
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
  final String app; // 'wa' or 'w4b'
  String? keeperPath;
  int keeperSize = 0;
  int keeperMs = 0;
  Item(this.path, this.size, this.modMs, this.kind, this.voice, this.app);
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
  final List<Item> all;
  ScanResult(
    this.dups,
    this.bigVideos,
    this.oldVoice,
    this.totalFiles,
    this.totalBytes,
    this.roots, [
    this.all = const [],
  ]);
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

typedef Progress = void Function(String stage, int done, int total);

Future<ScanResult> scan({Progress? onProgress}) async {
  final roots = findRoots();
  final rp = ReceivePort();
  final ep = ReceivePort();
  final done = Completer<ScanResult>();
  rp.listen((m) {
    if (m is List && m.length == 4 && m[0] == 'p') {
      onProgress?.call(m[1] as String, m[2] as int, m[3] as int);
    } else if (m is ScanResult) {
      if (!done.isCompleted) done.complete(m);
    } else if (m is String) {
      if (!done.isCompleted) done.completeError(Exception(m));
    }
  });
  ep.listen((_) {
    if (!done.isCompleted)
      done.completeError(Exception('scan isolate stopped'));
  });
  try {
    await Isolate.spawn(
      _entry,
      [rp.sendPort, roots],
      onError: ep.sendPort,
      onExit: ep.sendPort,
    );
    return await done.future;
  } finally {
    rp.close();
    ep.close();
  }
}

void _entry(List args) {
  final port = args[0] as SendPort;
  try {
    port.send(
      _scan(args[1] as List<String>, (a, b, c) => port.send(['p', a, b, c])),
    );
  } catch (e) {
    port.send('$e');
  }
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

void _walk(Directory d, List<Item> out, String app, void Function() tick) {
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
        _walk(e, out, app, tick);
      } else if (e is File &&
          FileSystemEntity.typeSync(e.path, followLinks: false) ==
              FileSystemEntityType.file) {
        final st = e.statSync();
        final low = e.path.toLowerCase();
        out.add(
          Item(
            e.path,
            st.size,
            st.modified.millisecondsSinceEpoch,
            _kindOf(name),
            low.contains('voice notes'),
            app,
          ),
        );
        tick();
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

String? _quick(String path, int size) {
  try {
    final raf = File(path).openSync();
    try {
      const n = 64 * 1024;
      final head = raf.readSync(n);
      List<int> tail = const [];
      if (size > n) {
        raf.setPositionSync(size - n);
        tail = raf.readSync(n);
      }
      return md5.convert([...head, ...tail]).toString();
    } finally {
      raf.closeSync();
    }
  } catch (_) {
    return null;
  }
}

/// Never delete every copy: a duplicate is skipped when its kept original is
/// also selected for deletion. Returns the items that may be deleted.
List<Item> safeToDelete(List<Item> selected, List<Item> skipped) {
  final paths = selected.map((e) => e.path).toSet();
  final ok = <Item>[];
  for (final i in selected) {
    if (i.keeperPath != null && paths.contains(i.keeperPath)) {
      skipped.add(i);
    } else {
      ok.add(i);
    }
  }
  return ok;
}

const bigVideoBytes = 30 * 1024 * 1024;
const oldVoiceDays = 30;

bool _dupEligible(Item i) {
  final low = i.path.toLowerCase();
  if (low.contains('stickers') ||
      low.contains('profile photo') ||
      low.contains('animated gif') ||
      low.contains('/wallpaper')) {
    return false;
  }
  return i.kind == kImage || i.kind == kVideo || i.kind == kAudio || i.voice;
}

ScanResult _scan(List<String> roots, [Progress? p]) {
  final all = <Item>[];
  var n = 0;
  for (final r in roots) {
    final app = (r.contains('w4b') || r.contains('WhatsApp Business'))
        ? 'w4b'
        : 'wa';
    _walk(Directory(r), all, app, () {
      n++;
      if (n % 200 == 0) p?.call('بجمع الملفات', n, 0);
    });
  }
  final total = all.fold<int>(0, (a, b) => a + b.size);

  final bySize = <String, List<Item>>{};
  for (final i in all) {
    if (i.size < 2048 || !_dupEligible(i)) continue;
    (bySize['${i.app}:${i.size}'] ??= []).add(i);
  }
  final groups = bySize.values.where((g) => g.length >= 2).toList();
  final dups = <Item>[];
  var gi = 0;
  for (final g in groups) {
    gi++;
    p?.call('بقارن الملفات المتشابهة', gi, groups.length);
    final byQuick = <String, List<Item>>{};
    for (final i in g) {
      final q = _quick(i.path, i.size);
      if (q != null) (byQuick[q] ??= []).add(i);
    }
    final byHash = <String, List<Item>>{};
    for (final qg in byQuick.values) {
      if (qg.length < 2) continue;
      for (final i in qg) {
        final h = _hash(i.path);
        if (h != null) (byHash['${i.size}:$h'] ??= []).add(i);
      }
    }
    for (final hg in byHash.values) {
      if (hg.length < 2) continue;
      hg.sort((a, b) => a.modMs.compareTo(b.modMs));
      final keep = hg.first;
      for (final d in hg.skip(1)) {
        d.keeperPath = keep.path;
        d.keeperSize = keep.size;
        d.keeperMs = keep.modMs;
        dups.add(d);
      }
    }
  }
  dups.sort((a, b) => b.size.compareTo(a.size));

  final dupPaths = dups.map((e) => e.path).toSet();
  final keeperPaths = dups.map((e) => e.keeperPath).toSet();
  final big =
      all
          .where(
            (i) =>
                i.kind == kVideo &&
                i.size >= bigVideoBytes &&
                !dupPaths.contains(i.path),
          )
          .toList()
        ..sort((a, b) => b.size.compareTo(a.size));

  final cutoff = DateTime.now()
      .subtract(const Duration(days: oldVoiceDays))
      .millisecondsSinceEpoch;
  final voice =
      all
          .where(
            (i) =>
                i.voice &&
                i.modMs < cutoff &&
                !dupPaths.contains(i.path) &&
                !keeperPaths.contains(i.path),
          )
          .toList()
        ..sort((a, b) => a.modMs.compareTo(b.modMs));

  return ScanResult(dups, big, voice, all.length, total, roots, all);
}

ScanResult scanSync(List<String> r) => _scan(r);
