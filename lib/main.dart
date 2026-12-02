import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:open_filex/open_filex.dart';
import 'package:permission_handler/permission_handler.dart';

import 'scanner.dart';

const bg1 = Color(0xFF0B1220);
const bg2 = Color(0xFF0F2A2E);
const accent = Color(0xFF2EE59D);
const card = Color(0x1AFFFFFF);
const muted = Color(0xFF9FB0C3);

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  PaintingBinding.instance.imageCache.maximumSizeBytes = 30 << 20;
  PaintingBinding.instance.imageCache.maximumSize = 200;
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light,
      systemNavigationBarColor: bg2,
      systemNavigationBarIconBrightness: Brightness.light,
    ),
  );
  runApp(const App());
}

String fmt(int b) => '\u202A${_fmt(b)}\u202C';

String _fmt(int b) {
  if (b < 1024) return '$b B';
  final kb = b / 1024;
  if (kb < 1024) return '${kb.toStringAsFixed(0)} KB';
  final mb = kb / 1024;
  if (mb < 1024) return '${mb.toStringAsFixed(mb < 10 ? 1 : 0)} MB';
  return '${(mb / 1024).toStringAsFixed(2)} GB';
}

String ago(int ms) {
  final d = DateTime.now().difference(DateTime.fromMillisecondsSinceEpoch(ms));
  if (d.inDays >= 365) return 'من ${d.inDays ~/ 365} سنة';
  if (d.inDays >= 30) return 'من ${d.inDays ~/ 30} شهر';
  if (d.inDays >= 1) return 'من ${d.inDays} يوم';
  return 'النهارده';
}

class App extends StatelessWidget {
  final Widget? home;
  const App({super.key, this.home});
  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    title: 'منظف واتساب',
    locale: const Locale('ar'),
    supportedLocales: const [Locale('ar')],
    localizationsDelegates: const [
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    theme: ThemeData(
      brightness: Brightness.dark,
      fontFamily: 'Tajawal',
      colorScheme: const ColorScheme.dark(primary: accent),
      scaffoldBackgroundColor: bg1,
      useMaterial3: true,
    ),
    home: home ?? const Home(),
  );
}

class Bg extends StatelessWidget {
  final Widget child;
  const Bg({super.key, required this.child});
  @override
  Widget build(BuildContext context) => Container(
    decoration: const BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [bg1, bg2],
      ),
    ),
    child: child,
  );
}

class Glass extends StatelessWidget {
  final Widget child;
  final EdgeInsets padding;
  final VoidCallback? onTap;
  const Glass({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(18),
    this.onTap,
  });
  @override
  Widget build(BuildContext context) => Material(
    color: card,
    borderRadius: BorderRadius.circular(24),
    child: InkWell(
      borderRadius: BorderRadius.circular(24),
      onTap: onTap,
      child: Container(
        padding: padding,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: const Color(0x22FFFFFF)),
        ),
        child: child,
      ),
    ),
  );
}

enum Phase { checking, needPerm, noWa, scanning, done, error }

class Home extends StatefulWidget {
  final ScanResult? demo;
  const Home({super.key, this.demo});
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> with WidgetsBindingObserver {
  Phase phase = Phase.checking;
  ScanResult? res;
  bool askedSettings = false;
  bool scanning = false;
  String progText = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.demo != null) {
      res = widget.demo;
      phase = Phase.done;
    } else {
      _start();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed && phase == Phase.needPerm) _start();
  }

  Future<bool> _hasAccess() async {
    if (findRoots().isNotEmpty) {
      // roots visible: make sure we can actually list one
      try {
        Directory(findRoots().first).listSync();
        return true;
      } catch (_) {}
    }
    return false;
  }

  Future<void> _start() async {
    setState(() => phase = Phase.checking);
    if (await _hasAccess()) return _scan();
    final st = await Permission.storage.status;
    final mg = await Permission.manageExternalStorage.status;
    if (!st.isGranted && !mg.isGranted) {
      setState(() => phase = Phase.needPerm);
      return;
    }
    if (findRoots().isEmpty) {
      setState(() => phase = Phase.noWa);
      return;
    }
    _scan();
  }

  Future<void> _askPerm() async {
    await Permission.storage.request();
    if (await _hasAccess()) return _scan();
    final r = await Permission.manageExternalStorage.request();
    if (r.isGranted || await _hasAccess()) {
      _start();
    } else if (r.isPermanentlyDenied) {
      await openAppSettings();
    }
  }

  Future<void> _scan() async {
    if (scanning) return;
    scanning = true;
    setState(() {
      phase = Phase.scanning;
      progText = '';
    });
    try {
      final r = await scan(
        onProgress: (st, d, t) {
          if (!mounted) return;
          setState(() => progText = t > 0 ? '$st ($d من $t)' : '$st ($d ملف)');
        },
      );
      if (!mounted) return;
      setState(() {
        res = r;
        phase = r.roots.isEmpty ? Phase.noWa : Phase.done;
      });
    } catch (_) {
      if (mounted) setState(() => phase = Phase.error);
    } finally {
      scanning = false;
    }
  }

  Future<void> _open(
    String title,
    List<Item> items,
    bool pre,
    IconData ic, {
    bool filterable = false,
  }) async {
    final deleted = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => Review(
          title: title,
          items: items,
          preselect: pre,
          filterable: filterable,
        ),
      ),
    );
    if (deleted == true) _scan();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Bg(
        child: SafeArea(
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 300),
            child: _body(),
          ),
        ),
      ),
    );
  }

  Widget _center(
    IconData icon,
    String title,
    String sub, {
    String? btn,
    VoidCallback? on,
    bool spin = false,
  }) {
    return Center(
      key: ValueKey(title),
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (spin)
              const SizedBox(
                width: 56,
                height: 56,
                child: CircularProgressIndicator(strokeWidth: 4, color: accent),
              )
            else
              Container(
                width: 96,
                height: 96,
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  color: Color(0x2210E08A),
                ),
                child: Icon(icon, size: 46, color: accent),
              ),
            const SizedBox(height: 28),
            Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 10),
            Text(
              sub,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 16, color: muted, height: 1.6),
            ),
            if (btn != null) ...[
              const SizedBox(height: 28),
              FilledButton(
                onPressed: on,
                style: FilledButton.styleFrom(
                  backgroundColor: accent,
                  foregroundColor: const Color(0xFF062016),
                  minimumSize: const Size(200, 54),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(27),
                  ),
                  textStyle: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    fontFamily: 'Tajawal',
                  ),
                ),
                child: Text(btn),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _body() {
    switch (phase) {
      case Phase.checking:
        return _center(
          Icons.cleaning_services_rounded,
          'منظف واتساب',
          '',
          spin: true,
        );
      case Phase.scanning:
        return _center(
          Icons.search,
          'بفحص ملفات واتساب...',
          '${progText.isEmpty ? 'بجهز الفحص' : progText}\nممكن ياخد دقيقة لو الملفات كتير. كله جوه موبايلك.',
          spin: true,
        );
      case Phase.needPerm:
        return _center(
          Icons.folder_open_rounded,
          'محتاج إذن الملفات',
          'عشان أقدر أشوف صور وفيديوهات واتساب وأعرضها عليك. مبنبعتش أي حاجة لأي مكان، والمسح مش بيحصل غير بعد ما تأكد.',
          btn: 'السماح بالوصول',
          on: _askPerm,
        );
      case Phase.noWa:
        return _center(
          Icons.sentiment_neutral_rounded,
          'مش لاقي ملفات واتساب',
          'اتأكد إن واتساب متسطب وفيه ميديا على الموبايل.',
          btn: 'فحص تاني',
          on: _start,
        );
      case Phase.error:
        return _center(
          Icons.error_outline_rounded,
          'حصلت مشكلة في الفحص',
          'حاول تاني. لو اتكررت، اقفل التطبيق وافتحه.',
          btn: 'فحص تاني',
          on: _scan,
        );
      case Phase.done:
        return _done();
    }
  }

  Widget _done() {
    final r = res!;
    final reclaim = r.sum(r.dups) + r.sum(r.bigVideos) + r.sum(r.oldVoice);
    return ListView(
      key: const ValueKey('done'),
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 32),
      children: [
        const Text(
          'منظف واتساب',
          style: TextStyle(fontSize: 28, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 4),
        Text(
          '${r.totalFiles} ملف، حجمهم ${fmt(r.totalBytes)}',
          style: const TextStyle(color: muted, fontSize: 15),
        ),
        const SizedBox(height: 20),
        Glass(
          padding: const EdgeInsets.symmetric(vertical: 30, horizontal: 20),
          child: Column(
            children: [
              const Text(
                'تقدر توفر',
                style: TextStyle(color: muted, fontSize: 16),
              ),
              const SizedBox(height: 6),
              Text(
                fmt(reclaim),
                style: const TextStyle(
                  fontSize: 46,
                  fontWeight: FontWeight.w700,
                  color: accent,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        _cat(
          'ملفات مكررة',
          'نسخ زيادة من نفس الملف، النسخة الأقدم بتفضل',
          Icons.copy_all_rounded,
          r.dups,
          false,
        ),
        _cat(
          'فيديوهات كبيرة',
          'أكبر من ${fmt(bigVideoBytes)}',
          Icons.videocam_rounded,
          r.bigVideos,
          false,
        ),
        _cat(
          'رسائل صوتية قديمة',
          'أقدم من $oldVoiceDays يوم (بتشمل اللي انت بعته كمان)',
          Icons.mic_rounded,
          r.oldVoice,
          false,
        ),
        _browseCard(r),
        const SizedBox(height: 12),
        Center(
          child: TextButton.icon(
            onPressed: _scan,
            icon: const Icon(Icons.refresh_rounded, color: muted),
            label: const Text(
              'فحص تاني',
              style: TextStyle(color: muted, fontSize: 16),
            ),
          ),
        ),
      ],
    );
  }

  Widget _browseCard(ScanResult r) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Glass(
        onTap: r.all.isEmpty
            ? null
            : () => _open(
                'كل ملفات واتساب',
                r.all,
                false,
                Icons.folder_rounded,
                filterable: true,
              ),
        child: Row(
          children: [
            Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(
                color: const Color(0x2210E08A),
                borderRadius: BorderRadius.circular(16),
              ),
              child: const Icon(
                Icons.grid_view_rounded,
                color: accent,
                size: 28,
              ),
            ),
            const SizedBox(width: 14),
            const Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'تصفح كل الملفات',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                  ),
                  SizedBox(height: 2),
                  Text(
                    'اختار بنفسك اللي مش محتاجه',
                    style: TextStyle(color: muted, fontSize: 14),
                  ),
                ],
              ),
            ),
            Text(
              '${r.all.length} ملف',
              style: const TextStyle(color: muted, fontSize: 13),
            ),
          ],
        ),
      ),
    );
  }

  Widget _cat(String t, String sub, IconData ic, List<Item> items, bool pre) {
    final empty = items.isEmpty;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Glass(
        onTap: empty ? null : () => _open(t, items, pre, ic),
        child: Row(
          children: [
            Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(
                color: const Color(0x2210E08A),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Icon(ic, color: accent, size: 28),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    t,
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(sub, style: const TextStyle(color: muted, fontSize: 14)),
                ],
              ),
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  empty ? '—' : fmt(items.fold(0, (a, b) => a + b.size)),
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  empty ? 'نضيف' : '${items.length} ملف',
                  style: const TextStyle(color: muted, fontSize: 13),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class Review extends StatefulWidget {
  final String title;
  final List<Item> items;
  final bool preselect;
  final bool filterable;
  const Review({
    super.key,
    required this.title,
    required this.items,
    required this.preselect,
    this.filterable = false,
  });
  @override
  State<Review> createState() => _ReviewState();
}

class _ReviewState extends State<Review> {
  late final Set<String> sel;
  bool busy = false;
  bool showF = false;
  int fType = -1, fSize = 0, fAge = 0, fSort = 0;
  late List<Item> view = widget.items;

  static const typeL = {
    -1: 'الكل',
    kImage: 'صور',
    kVideo: 'فيديو',
    kAudio: 'صوت',
    kOther: 'مستندات وغيره',
  };
  static const sizeL = {0: 'أي حجم', 1: '+1 MB', 10: '+10 MB', 50: '+50 MB'};
  static const ageL = {
    0: 'أي تاريخ',
    30: 'أقدم من شهر',
    180: 'أقدم من 6 شهور',
    365: 'أقدم من سنة',
  };
  static const sortL = {0: 'الأكبر', 1: 'الأقدم', 2: 'الأحدث'};

  void _refilter() {
    final cut = DateTime.now()
        .subtract(Duration(days: fAge))
        .millisecondsSinceEpoch;
    final l = widget.items
        .where(
          (i) =>
              (fType == -1 || i.kind == fType) &&
              i.size >= fSize * 1048576 &&
              (fAge == 0 || i.modMs < cut),
        )
        .toList();
    if (fSort == 0) l.sort((a, b) => b.size.compareTo(a.size));
    if (fSort == 1) l.sort((a, b) => a.modMs.compareTo(b.modMs));
    if (fSort == 2) l.sort((a, b) => b.modMs.compareTo(a.modMs));
    final vis = l.map((e) => e.path).toSet();
    final before = sel.length;
    sel.removeWhere((p) => !vis.contains(p));
    view = l;
    final dropped = before - sel.length;
    if (dropped > 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('اتشال تحديد $dropped ملف عشان الفلتر خباهم')),
        );
      });
    }
  }

  Widget _chips(Map<int, String> m, int cur, void Function(int) on) {
    return SizedBox(
      height: 40,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        children: [
          for (final e in m.entries)
            Padding(
              padding: const EdgeInsetsDirectional.only(end: 8),
              child: ChoiceChip(
                label: Text(e.value),
                selected: cur == e.key,
                showCheckmark: false,
                selectedColor: accent,
                backgroundColor: const Color(0x1AFFFFFF),
                side: const BorderSide(color: Color(0x22FFFFFF)),
                labelStyle: TextStyle(
                  fontFamily: 'Tajawal',
                  color: cur == e.key ? const Color(0xFF062016) : Colors.white,
                ),
                onSelected: busy
                    ? null
                    : (_) => setState(() {
                        on(e.key);
                        _refilter();
                      }),
              ),
            ),
        ],
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    sel = widget.preselect
        ? widget.items.map((e) => e.path).toSet()
        : <String>{};
    if (widget.filterable) _refilter();
  }

  int get selBytes => widget.items
      .where((e) => sel.contains(e.path))
      .fold(0, (a, b) => a + b.size);

  Future<void> _delete() async {
    final n = sel.length;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => Directionality(
        textDirection: ui.TextDirection.rtl,
        child: AlertDialog(
          backgroundColor: const Color(0xFF16222E),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
          ),
          title: const Text('تأكيد المسح'),
          content: Text(
            'هتمسح $n ملف (${fmt(selBytes)}) من الموبايل نهائي. مفيش رجوع.',
            style: const TextStyle(color: muted, height: 1.6),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('إلغاء', style: TextStyle(color: muted)),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFFFF5C6C),
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.pop(c, true),
              child: const Text('امسح'),
            ),
          ],
        ),
      ),
    );
    if (ok != true) return;
    setState(() => busy = true);
    var done = 0, freed = 0;
    final failed = <String>[];
    final skipped = <String>[];
    final skippedKeep = <Item>[];
    final todo = safeToDelete(
      widget.items.where((e) => sel.contains(e.path)).toList(),
      skippedKeep,
    );
    skipped.addAll(skippedKeep.map((e) => e.name));
    for (final it in todo) {
      try {
        final kp = it.keeperPath;
        if (kp != null) {
          final kf = File(kp);
          if (!kf.existsSync() ||
              kf.lengthSync() != it.keeperSize ||
              kf.lastModifiedSync().millisecondsSinceEpoch != it.keeperMs) {
            skipped.add(it.name);
            continue;
          }
        }
        await File(it.path).delete();
        done++;
        freed += it.size;
      } catch (_) {
        failed.add(it.name);
      }
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('اتمسح $done ملف، رجع ${fmt(freed)}')),
    );
    if (failed.isNotEmpty || skipped.isNotEmpty) {
      await showDialog<void>(
        context: context,
        builder: (c) => Directionality(
          textDirection: ui.TextDirection.rtl,
          child: AlertDialog(
            backgroundColor: const Color(0xFF16222E),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(24),
            ),
            title: const Text('في ملفات متمسحتش'),
            content: SingleChildScrollView(
              child: Text(
                [
                  if (failed.isNotEmpty)
                    'فشل المسح (${failed.length}):\n${failed.take(15).join('\n')}',
                  if (skipped.isNotEmpty)
                    'اتخطيت عشان النسخة الأصلية مش موجودة أو اتغيرت أو انت محددها للمسح معاها (${skipped.length}):\n${skipped.take(15).join('\n')}',
                ].join('\n\n'),
                style: const TextStyle(color: muted, height: 1.6),
              ),
            ),
            actions: [
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: accent,
                  foregroundColor: const Color(0xFF062016),
                ),
                onPressed: () => Navigator.pop(c),
                child: const Text('تمام'),
              ),
            ],
          ),
        ),
      );
    }
    if (!mounted) return;
    Navigator.pop(context, true);
  }

  IconData _ic(Item i) => i.kind == kVideo
      ? Icons.play_circle_fill_rounded
      : i.kind == kAudio
      ? Icons.mic_rounded
      : Icons.insert_drive_file_rounded;

  Widget _thumb(Item i) {
    return GestureDetector(
      onTap: () async {
        try {
          await OpenFilex.open(i.path);
        } catch (_) {}
      },
      child: ClipRRect(
        borderRadius: BorderRadius.circular(14),
        child: SizedBox(
          width: 60,
          height: 60,
          child: i.kind == kImage
              ? Image.file(
                  File(i.path),
                  fit: BoxFit.cover,
                  cacheWidth: 150,
                  errorBuilder: (_, __, ___) => Container(
                    color: const Color(0x22FFFFFF),
                    child: const Icon(
                      Icons.image_not_supported_rounded,
                      color: muted,
                    ),
                  ),
                )
              : Container(
                  color: const Color(0x22FFFFFF),
                  child: Icon(_ic(i), color: accent, size: 30),
                ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final all = view.isNotEmpty && sel.length == view.length;
    return PopScope(
      canPop: !busy,
      child: Scaffold(
        body: Bg(
          child: SafeArea(
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
                  child: Row(
                    children: [
                      IconButton(
                        onPressed: busy
                            ? null
                            : () => Navigator.pop(context, false),
                        icon: const Icon(Icons.arrow_forward_rounded),
                      ),
                      Expanded(
                        child: Text(
                          widget.title,
                          style: const TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      TextButton(
                        onPressed: busy
                            ? null
                            : () => setState(() {
                                if (all) {
                                  sel.clear();
                                } else {
                                  sel.addAll(view.map((e) => e.path));
                                }
                              }),
                        child: Text(
                          all ? 'إلغاء الكل' : 'تحديد الكل',
                          style: const TextStyle(color: accent, fontSize: 16),
                        ),
                      ),
                    ],
                  ),
                ),
                if (widget.filterable) ...[
                  _chips(typeL, fType, (v) => fType = v),
                  if (showF) ...[
                    const SizedBox(height: 6),
                    _chips(sizeL, fSize, (v) => fSize = v),
                    const SizedBox(height: 6),
                    _chips(ageL, fAge, (v) => fAge = v),
                    const SizedBox(height: 6),
                    _chips(sortL, fSort, (v) => fSort = v),
                  ],
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 0, 20, 0),
                    child: Row(
                      children: [
                        TextButton.icon(
                          onPressed: () => setState(() => showF = !showF),
                          icon: Icon(
                            showF
                                ? Icons.expand_less_rounded
                                : Icons.tune_rounded,
                            color: accent,
                            size: 20,
                          ),
                          label: Text(
                            showF ? 'إخفاء الفلاتر' : 'حجم · تاريخ · ترتيب',
                            style: const TextStyle(color: accent, fontSize: 14),
                          ),
                        ),
                        const Spacer(),
                        Text(
                          '${view.length} ملف · ${fmt(view.fold(0, (a, b) => a + b.size))}',
                          style: const TextStyle(color: muted, fontSize: 13),
                        ),
                      ],
                    ),
                  ),
                ],
                Expanded(
                  child: view.isEmpty
                      ? const Center(
                          child: Text(
                            'مفيش ملفات بالفلتر ده',
                            style: TextStyle(color: muted, fontSize: 16),
                          ),
                        )
                      : ListView.builder(
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                          itemCount: view.length,
                          itemBuilder: (c, idx) {
                            final i = view[idx];
                            final on = sel.contains(i.path);
                            return Padding(
                              padding: const EdgeInsets.only(bottom: 10),
                              child: Glass(
                                padding: const EdgeInsets.all(10),
                                onTap: busy
                                    ? null
                                    : () => setState(
                                        () => on
                                            ? sel.remove(i.path)
                                            : sel.add(i.path),
                                      ),
                                child: Row(
                                  children: [
                                    _thumb(i),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            fmt(i.size),
                                            style: const TextStyle(
                                              fontSize: 17,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                          const SizedBox(height: 2),
                                          if (i.keeperPath != null)
                                            Text(
                                              'نسخة زيادة. الأصل هيفضل في: ${i.keeperPath!.split('/').reversed.skip(1).first} (${ago(i.keeperMs)})',
                                              maxLines: 2,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                color: accent,
                                                fontSize: 13,
                                              ),
                                            ),
                                          Text(
                                            '${i.folder} · ${ago(i.modMs)}',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              color: muted,
                                              fontSize: 13,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    Checkbox(
                                      value: on,
                                      activeColor: accent,
                                      checkColor: const Color(0xFF062016),
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      onChanged: busy
                                          ? null
                                          : (v) => setState(
                                              () => v == true
                                                  ? sel.add(i.path)
                                                  : sel.remove(i.path),
                                            ),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                ),
                Container(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
                  decoration: const BoxDecoration(
                    color: Color(0xCC0B1220),
                    border: Border(top: BorderSide(color: Color(0x22FFFFFF))),
                  ),
                  child: SizedBox(
                    width: double.infinity,
                    height: 56,
                    child: FilledButton(
                      onPressed: sel.isEmpty || busy ? null : _delete,
                      style: FilledButton.styleFrom(
                        backgroundColor: accent,
                        foregroundColor: const Color(0xFF062016),
                        disabledBackgroundColor: const Color(0x22FFFFFF),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(28),
                        ),
                        textStyle: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                          fontFamily: 'Tajawal',
                        ),
                      ),
                      child: busy
                          ? const SizedBox(
                              width: 24,
                              height: 24,
                              child: CircularProgressIndicator(
                                strokeWidth: 3,
                                color: Colors.white70,
                              ),
                            )
                          : Text(
                              sel.isEmpty
                                  ? 'اختار ملفات'
                                  : 'امسح ${sel.length} ملف (${fmt(selBytes)})',
                            ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
