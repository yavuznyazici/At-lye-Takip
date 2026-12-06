import 'dart:io';
import 'dart:ui' as ui;

import 'package:image_picker/image_picker.dart';

import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:screenshot/screenshot.dart';
import 'package:share_plus/share_plus.dart';
import 'package:sqflite/sqflite.dart';

final GlobalKey<NavigatorState> appNavigatorKey = GlobalKey<NavigatorState>();

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AppDb.instance.database;
  await AppDb.instance.archiveBeforeToday();
  await ReminderService.instance.initialize();
  runApp(const AtolyeTakipApp());
  await ReminderService.instance.scheduleWeekdayReminders();
}

class ReminderService {
  ReminderService._();
  static final ReminderService instance = ReminderService._();
  final FlutterLocalNotificationsPlugin plugin = FlutterLocalNotificationsPlugin();
  bool _initialized = false;

  Future<void> initialize() async {
    if (_initialized) return;
    tzdata.initializeTimeZones();
    // Uygulamanın kullanıldığı yerel saat: İstanbul.
    tz.setLocalLocation(tz.getLocation('Europe/Istanbul'));
    const settings = InitializationSettings(
      android: AndroidInitializationSettings('@mipmap/ic_launcher'),
    );
    await plugin.initialize(
      settings,
      onDidReceiveNotificationResponse: _onNotificationResponse,
    );
    final android = plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
    await android?.requestNotificationsPermission();
    _initialized = true;
  }

  NotificationDetails get _details => const NotificationDetails(
    android: AndroidNotificationDetails(
      'atolye_weekday_reminder',
      'Atölye rapor hatırlatmaları',
      channelDescription: 'Hafta içi günlük atölye raporu hatırlatması',
      importance: Importance.high,
      priority: Priority.high,
      actions: <AndroidNotificationAction>[
        AndroidNotificationAction('ok', 'OK', cancelNotification: true),
        AndroidNotificationAction('snooze', 'Ertele', showsUserInterface: true),
      ],
    ),
  );

  Future<void> scheduleWeekdayReminders() async {
    if (!_initialized) return;
    final now = tz.TZDateTime.now(tz.local);
    for (var weekday = DateTime.monday; weekday <= DateTime.friday; weekday++) {
      var next = tz.TZDateTime(tz.local, now.year, now.month, now.day, 16);
      while (next.weekday != weekday || !next.isAfter(now)) {
        next = next.add(const Duration(days: 1));
      }
      await plugin.zonedSchedule(
        1600 + weekday,
        'Atölye Raporunu Doldur',
        'Günlük atölye raporunu doldurmayı unutmayın.',
        next,
        _details,
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        matchDateTimeComponents: DateTimeComponents.dayOfWeekAndTime,
        payload: 'daily_report',
      );
    }
  }

  Future<void> _onNotificationResponse(NotificationResponse response) async {
    if (response.actionId == 'ok') return;
    if (response.actionId == 'snooze' || (response.actionId == null && response.payload == 'daily_report')) {
      await Future<void>.delayed(const Duration(milliseconds: 350));
      final context = appNavigatorKey.currentContext;
      if (context == null) return;
      final minutes = await showDialog<int>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Hatırlatmayı ertele'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            const Text('Bildirim kaç dakika sonra tekrar gösterilsin?'),
            const SizedBox(height: 8),
            for (final minute in [5, 10, 15, 20, 30])
              ListTile(
                dense: true,
                title: Text('$minute dakika'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.pop(dialogContext, minute),
              ),
          ]),
          actions: [TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Vazgeç'))],
        ),
      );
      if (minutes != null) await snooze(minutes);
    }
  }

  Future<void> snooze(int minutes) async {
    final when = tz.TZDateTime.now(tz.local).add(Duration(minutes: minutes));
    await plugin.zonedSchedule(
      1699,
      'Atölye Raporunu Doldur',
      'Erteleme süresi doldu. Günlük atölye raporunu doldurabilirsiniz.',
      when,
      _details,
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      payload: 'daily_report',
    );
  }
}

class AtolyeTakipApp extends StatelessWidget {
  const AtolyeTakipApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: appNavigatorKey,
      title: 'Atölye Takip',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFFB18432)),
        scaffoldBackgroundColor: const Color(0xFFF4F7FA),
        appBarTheme: const AppBarTheme(
          backgroundColor: Color(0xFFF4F7FA),
          foregroundColor: Color(0xFF202B3A),
          elevation: 0,
          centerTitle: false,
        ),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: Colors.white,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
        ),
      ),
      home: const HomePage(),
    );
  }
}

enum RecordType { fault, pending, completed, note }

extension RecordTypeLabel on RecordType {
  String get label {
    switch (this) {
      case RecordType.fault: return 'Açık Arızalar';
      case RecordType.pending: return 'Bekleyen İşler';
      case RecordType.completed: return 'Tamamlanan İşler';
      case RecordType.note: return 'Kişisel Notlar';
    }
  }
}

class WorkItem {
  final int? id;
  final RecordType type;
  final String title;
  final String description;
  final String location;
  final String crestStatus;
  final DateTime createdAt;
  final DateTime? completedAt;
  final bool archived;
  final bool deleted;
  final String photoPath;

  const WorkItem({
    this.id,
    required this.type,
    required this.title,
    required this.description,
    this.location = '',
    this.crestStatus = '',
    required this.createdAt,
    this.completedAt,
    this.archived = false,
    this.deleted = false,
    this.photoPath = '',
  });

  Map<String, Object?> toMap() => {
    'id': id,
    'type': type.name,
    'title': title,
    'description': description,
    'location': location,
    'crest_status': crestStatus,
    'created_at': createdAt.toIso8601String(),
    'completed_at': completedAt?.toIso8601String(),
    'archived': archived ? 1 : 0,
    'deleted': deleted ? 1 : 0,
    'photo_path': photoPath,
  };

  factory WorkItem.fromMap(Map<String, Object?> map) => WorkItem(
    id: map['id'] as int,
    type: RecordType.values.firstWhere((e) => e.name == map['type']),
    title: map['title'] as String,
    description: map['description'] as String,
    location: (map['location'] as String?) ?? '',
    crestStatus: (map['crest_status'] as String?) ?? '',
    createdAt: DateTime.parse(map['created_at'] as String),
    completedAt: map['completed_at'] == null
        ? null : DateTime.parse(map['completed_at'] as String),
    archived: (map['archived'] as int? ?? 0) == 1,
    deleted: (map['deleted'] as int? ?? 0) == 1,
    photoPath: (map['photo_path'] as String?) ?? '',
  );
}

class AppDb {
  AppDb._();
  static final AppDb instance = AppDb._();
  Database? _db;

  Future<Database> get database async {
    if (_db != null) return _db!;
    final base = await getDatabasesPath();
    _db = await openDatabase(
      p.join(base, 'atolye_takip.db'),
      version: 5,
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE work_items (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            type TEXT NOT NULL,
            title TEXT NOT NULL,
            description TEXT NOT NULL,
            location TEXT NOT NULL DEFAULT '',
            crest_status TEXT NOT NULL DEFAULT '',
            created_at TEXT NOT NULL,
            completed_at TEXT,
            archived INTEGER NOT NULL DEFAULT 0,
            deleted INTEGER NOT NULL DEFAULT 0,
            photo_path TEXT NOT NULL DEFAULT '',
            sort_order INTEGER NOT NULL DEFAULT 0
          )
        ''');
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) {
          await db.execute('ALTER TABLE work_items ADD COLUMN deleted INTEGER NOT NULL DEFAULT 0');
          await db.execute("ALTER TABLE work_items ADD COLUMN photo_path TEXT NOT NULL DEFAULT ''");
        }
        if (oldVersion < 3) {
          await db.execute('ALTER TABLE work_items ADD COLUMN sort_order INTEGER NOT NULL DEFAULT 0');
        }
        if (oldVersion < 4) {
          await db.execute("ALTER TABLE work_items ADD COLUMN crest_status TEXT NOT NULL DEFAULT ''");
        }
        if (oldVersion < 5) {
          final columns = await db.rawQuery('PRAGMA table_info(work_items)');
          final hasCrestStatus = columns.any((column) => column['name'] == 'crest_status');
          if (!hasCrestStatus) {
            await db.execute("ALTER TABLE work_items ADD COLUMN crest_status TEXT NOT NULL DEFAULT ''");
          }
        }
      },
    );
    return _db!;
  }

  Future<List<WorkItem>> all({bool archived = false, bool deleted = false}) async {
    final db = await database;
    final rows = await db.query(
      'work_items',
      where: 'archived = ? AND deleted = ?',
      whereArgs: [archived ? 1 : 0, deleted ? 1 : 0],
      orderBy: 'type ASC, sort_order DESC, created_at DESC, id DESC',
    );
    return rows.map(WorkItem.fromMap).toList();
  }

  Future<void> save(WorkItem item) async {
    final db = await database;
    if (item.id == null) {
      final maxRows = await db.rawQuery(
        'SELECT COALESCE(MAX(sort_order), 0) AS max_order FROM work_items WHERE type = ? AND archived = 0 AND deleted = 0',
        [item.type.name],
      );
      final nextOrder = (maxRows.first['max_order'] as int? ?? 0) + 1;
      final values = item.toMap()..remove('id')..['sort_order'] = nextOrder;
      await db.insert('work_items', values);
    } else {
      await db.update('work_items', item.toMap()..remove('id'),
          where: 'id = ?', whereArgs: [item.id]);
    }
  }

  Future<void> reorder(RecordType type, List<WorkItem> orderedItems) async {
    final db = await database;
    await db.transaction((txn) async {
      // Büyük sıra numarası listenin üstünde görünür.
      for (var i = 0; i < orderedItems.length; i++) {
        await txn.update('work_items', {'sort_order': orderedItems.length - i},
          where: 'id = ? AND type = ?', whereArgs: [orderedItems[i].id, type.name]);
      }
    });
  }

  Future<void> delete(int id) async {
    final db = await database;
    await db.update('work_items', {'deleted': 1}, where: 'id = ?', whereArgs: [id]);
  }

  Future<void> restore(int id) async {
    final db = await database;
    await db.update('work_items', {'deleted': 0}, where: 'id = ?', whereArgs: [id]);
  }

  Future<void> permanentlyDelete(int id) async {
    final db = await database;
    await db.delete('work_items', where: 'id = ?', whereArgs: [id]);
  }

  Future<void> complete(WorkItem item) async {
    final db = await database;
    final maxRows = await db.rawQuery(
      'SELECT COALESCE(MAX(sort_order), 0) AS max_order FROM work_items WHERE type = ? AND archived = 0 AND deleted = 0',
      [RecordType.completed.name],
    );
    final nextOrder = (maxRows.first['max_order'] as int? ?? 0) + 1;
    await db.update('work_items', {
      'type': RecordType.completed.name,
      'completed_at': DateTime.now().toIso8601String(),
      'sort_order': nextOrder,
    }, where: 'id = ?', whereArgs: [item.id]);
  }

  Future<void> archiveBeforeToday() async {
    final db = await database;
    final today = DateTime.now();
    final midnight = DateTime(today.year, today.month, today.day).toIso8601String();
    // Tamamlanma tarihi dünden eski olan işleri otomatik arşive taşı.
    // Eski sürüm kayıtlarında completed_at boşsa created_at kullanılır.
    await db.update('work_items', {'archived': 1},
      where: 'type = ? AND archived = 0 AND COALESCE(completed_at, created_at) < ?',
      whereArgs: [RecordType.completed.name, midnight]);
  }
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  List<WorkItem> items = [];
  bool loading = true;
  final ScreenshotController screenshotController = ScreenshotController();

  @override
  void initState() {
    super.initState();
    refresh();
  }

  Future<void> refresh() async {
    await AppDb.instance.archiveBeforeToday();
    final data = await AppDb.instance.all();
    if (!mounted) return;
    setState(() { items = data; loading = false; });
  }

  List<WorkItem> byType(RecordType type) => items.where((e) => e.type == type).toList();

  Future<void> add(RecordType type) async {
    final changed = await Navigator.push<bool>(context,
      MaterialPageRoute(builder: (_) => EditPage(type: type)));
    if (changed == true) refresh();
  }

  Future<void> edit(WorkItem item) async {
    final changed = await Navigator.push<bool>(context,
      MaterialPageRoute(builder: (_) => EditPage(item: item, type: item.type)));
    if (changed == true) refresh();
  }

  Future<void> showActions(WorkItem item) async {
    await showModalBottomSheet<void>(context: context, builder: (sheetContext) {
      return SafeArea(child: Wrap(children: [
        ListTile(leading: const Icon(Icons.edit_outlined), title: const Text('Düzenle'),
          onTap: () { Navigator.pop(sheetContext); edit(item); }),
        ListTile(leading: const Icon(Icons.arrow_upward_rounded), title: const Text('Yukarı taşı'),
          onTap: () async { Navigator.pop(sheetContext); await moveItem(item, -1); }),
        ListTile(leading: const Icon(Icons.arrow_downward_rounded), title: const Text('Aşağı taşı'),
          onTap: () async { Navigator.pop(sheetContext); await moveItem(item, 1); }),
        if (item.type == RecordType.fault || item.type == RecordType.pending)
          ListTile(leading: const Icon(Icons.check_circle_outline), title: const Text('Tamamlandı olarak işaretle'),
            onTap: () async { Navigator.pop(sheetContext); await AppDb.instance.complete(item); refresh(); }),
        ListTile(leading: const Icon(Icons.delete_outline, color: Colors.red), title: const Text('Sil'),
          onTap: () async { Navigator.pop(sheetContext); await AppDb.instance.delete(item.id!); refresh(); }),
      ]));
    });
  }

  Future<void> moveItem(WorkItem item, int direction) async {
    final sectionItems = byType(item.type);
    final currentIndex = sectionItems.indexWhere((e) => e.id == item.id);
    final targetIndex = currentIndex + direction;
    if (currentIndex < 0 || targetIndex < 0 || targetIndex >= sectionItems.length) return;
    final moved = sectionItems.removeAt(currentIndex);
    sectionItems.insert(targetIndex, moved);
    await AppDb.instance.reorder(item.type, sectionItems);
    await refresh();
  }

  Future<void> createJpgReport() async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final reportItems = items.where((e) {
      if (e.type == RecordType.fault || e.type == RecordType.pending) return true;
      if (e.type == RecordType.completed) {
        final done = e.completedAt ?? e.createdAt;
        return !done.isBefore(today) && done.isBefore(today.add(const Duration(days: 1)));
      }
      return false;
    }).toList();

    final faults = reportItems.where((e) => e.type == RecordType.fault).toList();
    final completed = reportItems.where((e) => e.type == RecordType.completed).toList();
    final pending = reportItems.where((e) => e.type == RecordType.pending).toList();

    // Metinlerin gerçek satır yüksekliğini ölçerek JPG için gereken toplam yüksekliği hesapla.
    double textHeight(String value, TextStyle style, double maxWidth) {
      if (value.trim().isEmpty) return style.fontSize! * 1.25;
      final painter = TextPainter(
        text: TextSpan(text: value, style: style),
        textDirection: ui.TextDirection.ltr,
      )..layout(maxWidth: maxWidth);
      return painter.height;
    }

    const reportWidth = 900.0;
    const innerTextWidth = 820.0;
    const faultBodyStyle = TextStyle(fontSize: 16, height: 1.35);
    const regularBodyStyle = TextStyle(fontSize: 16, height: 1.35, fontWeight: FontWeight.w600);
    const titleStyle = TextStyle(fontSize: 16, height: 1.3, fontWeight: FontWeight.w800);

    double sectionHeight(List<WorkItem> records, {required bool isFault}) {
      double height = 62; // Başlık, ayraç ve bölüm iç boşlukları
      if (records.isEmpty) return height + 24;
      for (final record in records) {
        height += 12; // kayıt üst-alt boşluğu
        if (isFault) {
          height += 23; // ekipman başlığı ve sağdaki kısa bilgiler
          height += textHeight(record.description, faultBodyStyle, innerTextWidth) + 3;
        } else {
          if (record.type == RecordType.completed &&
              record.title.isNotEmpty && record.title != 'Tamamlanan İş') {
            height += textHeight('${record.title} Arızası', titleStyle, innerTextWidth) + 2;
          }
          height += textHeight(record.description, regularBodyStyle, innerTextWidth);
        }
      }
      return height;
    }

    final calculatedHeight = 28 +
        sectionHeight(faults, isFault: true) +
        sectionHeight(completed, isFault: false) +
        sectionHeight(pending, isFault: false) +
        22; // Bölümler arası dar boşluklar ve rapor tarihi
    final targetHeight = calculatedHeight.ceilToDouble();

    final image = await screenshotController.captureFromWidget(
      Material(
        color: const Color(0xFFF4F7FA),
        child: SizedBox(
          width: reportWidth,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 14),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _ReportSection(title: 'AÇIK ARIZALAR', color: const Color(0xFFCF7777),
                  icon: Icons.warning_amber_rounded, compact: true, records: faults),
                const SizedBox(height: 6),
                _ReportSection(title: 'TAMAMLANAN İŞLER', color: const Color(0xFF278365),
                  icon: Icons.check_circle_outline, compact: true, records: completed),
                const SizedBox(height: 6),
                _ReportSection(title: 'BEKLEYEN İŞLER', color: const Color(0xFFB18432),
                  icon: Icons.pending_actions, compact: true, records: pending),
                const SizedBox(height: 5),
                Align(alignment: Alignment.centerRight, child: Text(DateFormat('dd.MM.yyyy').format(DateTime.now()),
                  style: const TextStyle(fontSize: 12, color: Colors.grey))),
              ],
            ),
          ),
        ),
      ),
      pixelRatio: 2,
      targetSize: Size(reportWidth, targetHeight),
    );
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/atolye_takip_rapor_${DateFormat('yyyyMMdd_HHmm').format(DateTime.now())}.jpg');
    await file.writeAsBytes(image);
    await Share.shareXFiles([XFile(file.path)], text: 'Atölye Takip Günlük Raporu');
  }

  @override
  Widget build(BuildContext context) {
    if (loading) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    return Scaffold(
      appBar: AppBar(
        title: const Text('Atölye Takip', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
        actions: [
          IconButton(tooltip: 'Çöp kutusu', onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const TrashPage())).then((_) => refresh()), icon: const Icon(Icons.delete_outline)),
          TextButton.icon(onPressed: () => Navigator.push(context,
            MaterialPageRoute(builder: (_) => const ArchivePage())).then((_) => refresh()),
            icon: const Icon(Icons.archive_outlined), label: const Text('Arşiv')),
          const SizedBox(width: 8),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: refresh,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
          children: [
            _HomeCard(title: 'AÇIK ARIZALAR', count: byType(RecordType.fault).length,
              color: const Color(0xFFCF7777), icon: Icons.warning_amber_rounded,
              items: byType(RecordType.fault), onAdd: () => add(RecordType.fault), onLongPress: showActions),
            _HomeCard(title: 'TAMAMLANAN İŞLER', count: byType(RecordType.completed).length,
              color: const Color(0xFF278365), icon: Icons.check_circle_outline,
              items: byType(RecordType.completed), onAdd: () => add(RecordType.completed), onLongPress: showActions),
            _HomeCard(title: 'BEKLEYEN İŞLER', count: byType(RecordType.pending).length,
              color: const Color(0xFFB18432), icon: Icons.pending_actions,
              items: byType(RecordType.pending), onAdd: () => add(RecordType.pending), onLongPress: showActions),
            _HomeCard(title: 'KİŞİSEL NOTLAR', count: byType(RecordType.note).length,
              color: const Color(0xFF54759A), icon: Icons.note_alt_outlined,
              items: byType(RecordType.note), onAdd: () => add(RecordType.note), onLongPress: showActions),
          ],
        ),
      ),
      floatingActionButtonLocation: FloatingActionButtonLocation.centerFloat,
      floatingActionButton: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          FloatingActionButton.extended(
            heroTag: 'newRecord',
            onPressed: () => showModalBottomSheet<void>(context: context, builder: (ctx) =>
              SafeArea(child: Wrap(children: [
                for (final t in RecordType.values)
                  ListTile(leading: Icon(_typeIcon(t)), title: Text('${t.label} ekle'),
                    onTap: () { Navigator.pop(ctx); add(t); }),
              ]))),
            icon: const Icon(Icons.add), label: const Text('Yeni kayıt'),
          ),
          FloatingActionButton.extended(
            heroTag: 'shareReport',
            onPressed: createJpgReport,
            icon: const Icon(Icons.chat), label: const Text('WhatsApp paylaş'),
            backgroundColor: const Color(0xFF278365), foregroundColor: Colors.white,
          ),
        ]),
      ),
    );
  }
}

IconData _typeIcon(RecordType type) {
  switch (type) {
    case RecordType.fault: return Icons.build_circle_outlined;
    case RecordType.pending: return Icons.pending_actions;
    case RecordType.completed: return Icons.task_alt;
    case RecordType.note: return Icons.note_alt_outlined;
  }
}

class _HomeCard extends StatelessWidget {
  final String title;
  final int count;
  final Color color;
  final IconData icon;
  final List<WorkItem> items;
  final VoidCallback onAdd;
  final Future<void> Function(WorkItem) onLongPress;

  const _HomeCard({required this.title, required this.count, required this.color,
    required this.icon, required this.items, required this.onAdd, required this.onLongPress});

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(bottom: 14),
      color: Colors.white,
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: color.withValues(alpha: .22))),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(icon, color: color, size: 27),
            const SizedBox(width: 10),
            Expanded(child: Text(title, style: TextStyle(color: color, fontSize: 16, fontWeight: FontWeight.w800))),
            Text('$count', style: TextStyle(color: color, fontSize: 24, fontWeight: FontWeight.w900)),
            IconButton(onPressed: onAdd, icon: Icon(Icons.add_circle_outline, color: color)),
          ]),
          const Divider(height: 14),
          if (items.isEmpty)
            const Padding(padding: EdgeInsets.symmetric(vertical: 10),
              child: Text('Henüz kayıt yok', style: TextStyle(color: Colors.black45)))
          else
            ...items.map((item) => _HomeItemRow(item: item, onLongPress: onLongPress)),
          Align(alignment: Alignment.centerRight, child: TextButton(onPressed: onAdd, child: const Text('Kayıt ekle'))),
        ]),
      ),
    );
  }
}


class _HomeItemRow extends StatefulWidget {
  final WorkItem item;
  final Future<void> Function(WorkItem) onLongPress;
  const _HomeItemRow({required this.item, required this.onLongPress});
  @override
  State<_HomeItemRow> createState() => _HomeItemRowState();
}

class _HomeItemRowState extends State<_HomeItemRow> {
  bool pressed = false;
  bool longPressed = false;
  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    return GestureDetector(
      onTapDown: (_) => setState(() { pressed = true; longPressed = false; }),
      onTapCancel: () => setState(() { pressed = false; longPressed = false; }),
      onTapUp: (_) => setState(() { pressed = false; longPressed = false; }),
      onLongPress: () { setState(() { pressed = false; longPressed = true; }); widget.onLongPress(item).whenComplete(() { if (mounted) setState(() => longPressed = false); }); },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 100),
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 8),
        decoration: BoxDecoration(
          color: longPressed ? const Color(0xFFFFE7A3) : (pressed ? const Color(0xFFE8EAED) : Colors.transparent),
          borderRadius: BorderRadius.circular(9),
        ),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.all(9),
          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(9), border: Border.all(color: const Color(0xFFD9DEE5))),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (item.type == RecordType.fault)
              Text(item.title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: Color(0xFF202124))),
            if (item.type == RecordType.completed && item.title.trim().isNotEmpty && item.title != 'Tamamlanan İş')
              Text('${item.title} Arızası', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: Color(0xFF202124))),
            Text(item.description, maxLines: 3, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Color(0xFF30343A))),
            if (item.type == RecordType.note && item.photoPath.isNotEmpty && File(item.photoPath).existsSync()) ...[
              const SizedBox(height: 7),
              GestureDetector(onTap: () => _showPhoto(context, item.photoPath), child: ClipRRect(borderRadius: BorderRadius.circular(8), child: Image.file(File(item.photoPath), height: 110, width: 150, fit: BoxFit.cover))),
            ],
          ]),
        ),
      ),
    );
  }
}


void _showPhoto(BuildContext context, String path) {
  showDialog<void>(context: context, builder: (_) => Dialog(backgroundColor: Colors.black, insetPadding: const EdgeInsets.all(12), child: GestureDetector(onTap: () => Navigator.pop(context), child: InteractiveViewer(minScale: 0.5, maxScale: 5, child: Image.file(File(path), fit: BoxFit.contain)))));
}

class EditPage extends StatefulWidget {
  final RecordType type;
  final WorkItem? item;
  const EditPage({super.key, required this.type, this.item});
  @override
  State<EditPage> createState() => _EditPageState();
}

class _EditPageState extends State<EditPage> {
  final formKey = GlobalKey<FormState>();
  late final TextEditingController title;
  late final TextEditingController description;
  late final TextEditingController location;
  late DateTime createdAt;
  String crestStatus = '';
  String photoPath = '';
  final ImagePicker picker = ImagePicker();

  @override
  void initState() {
    super.initState();
    title = TextEditingController(text: widget.item?.title ?? '');
    description = TextEditingController(text: widget.item?.description ?? '');
    location = TextEditingController(text: widget.item?.location ?? '');
    createdAt = widget.item?.createdAt ?? DateTime.now();
    crestStatus = widget.item?.crestStatus ?? '';
    photoPath = widget.item?.photoPath ?? '';
  }

  @override
  void dispose() {
    title.dispose(); description.dispose(); location.dispose(); super.dispose();
  }

  Future<void> choosePhoto(ImageSource source) async {
    final file = await picker.pickImage(source: source, imageQuality: 85, maxWidth: 1800);
    if (file != null) {
      final docs = await getApplicationDocumentsDirectory();
      final folder = Directory(p.join(docs.path, 'note_photos'));
      if (!await folder.exists()) await folder.create(recursive: true);
      final saved = await File(file.path).copy(p.join(folder.path, 'note_${DateTime.now().microsecondsSinceEpoch}.jpg'));
      if (mounted) setState(() => photoPath = saved.path);
    }
  }

  Future<void> chooseDate() async {
    final picked = await showDatePicker(context: context, initialDate: createdAt,
      firstDate: DateTime(2020), lastDate: DateTime(2100));
    if (picked != null) setState(() => createdAt = DateTime(picked.year, picked.month, picked.day));
  }

  Future<void> save() async {
    FocusScope.of(context).unfocus();

    if (widget.type == RecordType.fault &&
        crestStatus != 'Crest Var' &&
        crestStatus != 'Crest Yok') {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Lütfen Crest Var veya Crest Yok seçin.')),
      );
      return;
    }

    if (!formKey.currentState!.validate()) return;
    final item = WorkItem(
      id: widget.item?.id,
      type: widget.type,
      title: (widget.type == RecordType.completed ? (widget.item?.title ?? 'Tamamlanan İş') : widget.type == RecordType.pending ? 'Bekleyen İş' : title.text.trim()),
      description: description.text.trim(),
      location: widget.type == RecordType.fault ? location.text.trim() : '',
      crestStatus: widget.type == RecordType.fault ? crestStatus : '',
      createdAt: createdAt,
      completedAt: widget.type == RecordType.completed ? (widget.item?.completedAt ?? DateTime.now()) : widget.item?.completedAt,
      archived: widget.item?.archived ?? false,
      deleted: widget.item?.deleted ?? false,
      photoPath: photoPath,
    );
    await AppDb.instance.save(item);
    if (mounted) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final isFault = widget.type == RecordType.fault;
    final isNote = widget.type == RecordType.note;
    return Scaffold(
      appBar: AppBar(title: Text(widget.item == null ? 'Yeni ${widget.type.label}' : 'Kaydı düzenle')),
      body: Form(
        key: formKey,
        child: ListView(padding: const EdgeInsets.all(18), children: [
          if (widget.type == RecordType.fault) ...[
            TextFormField(controller: title, decoration: const InputDecoration(labelText: 'Ekipman bilgisi'),
              onChanged: (_) { if (mounted) setState(() {}); },
              validator: (v) {
                if (v == null || v.trim().isEmpty) return 'Bu alan zorunludur';
                if (widget.type == RecordType.fault && v.trim().length <= 3) return 'Uzun isim yaz Örn: FLU13';
                return null;
              }),
            if (isFault && title.text.trim().isNotEmpty && title.text.trim().length <= 3)
              const Padding(padding: EdgeInsets.only(top: 6), child: Text('Uzun isim yaz Örn: FLU13', style: TextStyle(color: Colors.red, fontWeight: FontWeight.w600))),
            const SizedBox(height: 14),
          ],
          TextFormField(controller: description, minLines: 3, maxLines: 6,
            decoration: const InputDecoration(labelText: 'Açıklama'),
            validator: (v) => (v == null || v.trim().isEmpty) ? 'Açıklama boş bırakılamaz' : null),
          if (isNote) ...[
            const SizedBox(height: 14),
            OutlinedButton.icon(onPressed: () => showModalBottomSheet<void>(context: context, builder: (ctx) => SafeArea(child: Wrap(children: [
              ListTile(leading: const Icon(Icons.photo_camera), title: const Text('Kameradan çek'), onTap: () { Navigator.pop(ctx); choosePhoto(ImageSource.camera); }),
              ListTile(leading: const Icon(Icons.photo_library), title: const Text('Galeriden seç'), onTap: () { Navigator.pop(ctx); choosePhoto(ImageSource.gallery); }),
            ]))), icon: const Icon(Icons.add_a_photo_outlined), label: const Text('Fotoğraf ekle')) ,
            if (photoPath.isNotEmpty && File(photoPath).existsSync()) ...[
              const SizedBox(height: 8),
              GestureDetector(onTap: () => _showPhoto(context, photoPath), child: ClipRRect(borderRadius: BorderRadius.circular(12), child: Image.file(File(photoPath), height: 190, fit: BoxFit.cover))),
              TextButton.icon(onPressed: () => setState(() => photoPath = ''), icon: const Icon(Icons.delete_outline), label: const Text('Fotoğrafı kaldır')),
            ],
          ],
          if (isFault) ...[
            const SizedBox(height: 14),
            TextFormField(controller: location, decoration: const InputDecoration(labelText: 'Konum / Park yeri'),
              validator: (v) => (v == null || v.trim().isEmpty) ? 'Konum bilgisi boş bırakılamaz' : null),
            const SizedBox(height: 14),
            OutlinedButton.icon(onPressed: chooseDate,
              icon: const Icon(Icons.calendar_today), label: Text('Oluşturulma tarihi: ${DateFormat('dd.MM.yyyy').format(createdAt)}')),
            const SizedBox(height: 14),
            const Text('Crest bilgisi', style: TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 6),
            FormField<String>(
              initialValue: crestStatus.isEmpty ? null : crestStatus,
              validator: (value) => (value == null || value.isEmpty) ? 'Crest Var veya Crest Yok seçilmelidir' : null,
              builder: (field) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                RadioListTile<String>(contentPadding: EdgeInsets.zero, dense: true,
                  title: const Text('Crest Var'), value: 'Crest Var', groupValue: field.value,
                  onChanged: (value) { field.didChange(value); setState(() => crestStatus = value ?? ''); }),
                RadioListTile<String>(contentPadding: EdgeInsets.zero, dense: true,
                  title: const Text('Crest Yok'), value: 'Crest Yok', groupValue: field.value,
                  onChanged: (value) { field.didChange(value); setState(() => crestStatus = value ?? ''); }),
                if (field.hasError) Padding(padding: const EdgeInsets.only(left: 12),
                  child: Text(field.errorText!, style: TextStyle(color: Theme.of(context).colorScheme.error, fontSize: 12))),
              ]),
            ),
          ],
          const SizedBox(height: 24),
          FilledButton.icon(onPressed: save, icon: const Icon(Icons.save_outlined), label: const Text('Kaydet')),
        ]),
      ),
    );
  }
}

class _ReportSection extends StatelessWidget {
  final String title;
  final Color color;
  final IconData icon;
  final List<WorkItem> records;
  final bool compact;

  const _ReportSection({
    required this.title,
    required this.color,
    required this.icon,
    required this.records,
    required this.compact,
  });

  @override
  Widget build(BuildContext context) {
    final headingSize = compact ? 16.0 : 20.0;
    final bodySize = compact ? 15.0 : 17.0;

    return Container(
      width: double.infinity,
      padding: EdgeInsets.fromLTRB(14, compact ? 7 : 13, 14, compact ? 6 : 12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: color.withValues(alpha: .22), width: 1),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: color, size: compact ? 21 : 24),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(color: color, fontSize: headingSize, fontWeight: FontWeight.w800),
                ),
              ),
              Text(
                '${records.length}',
                style: TextStyle(color: color, fontSize: headingSize + 2, fontWeight: FontWeight.w900),
              ),
            ],
          ),
          Divider(height: compact ? 12 : 17, thickness: 1),
          if (records.isEmpty)
            Text('Kayıt yok', style: TextStyle(fontSize: bodySize - 1, color: Colors.black45))
          else
            ...records.map((r) {
              return Padding(
                padding: EdgeInsets.symmetric(vertical: compact ? 3 : 5),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 5, right: 8),
                      child: Container(
                        width: 5,
                        height: 5,
                        decoration: const BoxDecoration(
                          color: Color(0xFF777777),
                          shape: BoxShape.circle,
                        ),
                      ),
                    ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (r.type == RecordType.fault) ...[
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: [
                                Expanded(
                                  flex: 4,
                                  child: Text(
                                    r.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: bodySize + 1,
                                      fontWeight: FontWeight.w800,
                                      color: const Color(0xFF202124),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  flex: 6,
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.end,
                                    children: [
                                      Expanded(
                                        child: Text(
                                          r.location,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          textAlign: TextAlign.right,
                                          style: const TextStyle(fontSize: 10.5, color: Color(0xFF858585)),
                                        ),
                                      ),
                                      const SizedBox(width: 4),
                                      Text(
                                        '· ${DateFormat('dd.MM.yyyy').format(r.createdAt)}',
                                        maxLines: 1,
                                        style: const TextStyle(fontSize: 10.5, color: Color(0xFF858585)),
                                      ),
                                      const SizedBox(width: 4),
                                      Text(
                                        '· ${r.crestStatus}',
                                        maxLines: 1,
                                        style: TextStyle(
                                          fontSize: 10.5,
                                          color: r.crestStatus == 'Crest Var'
                                              ? const Color(0xFF278365)
                                              : const Color(0xFFC94C4C),
                                          fontWeight: FontWeight.w800,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ]
                          else ...[
                            if (r.type == RecordType.completed && r.title.isNotEmpty && r.title != 'Tamamlanan İş')
                              Padding(
                                padding: const EdgeInsets.only(bottom: 2),
                                child: Text(
                                  '${r.title} Arızası',
                                  style: TextStyle(fontSize: bodySize, fontWeight: FontWeight.w800, color: const Color(0xFF30343A)),
                                ),
                              ),
                            Text(
                              r.description,
                              style: TextStyle(fontSize: bodySize - 1, fontWeight: FontWeight.w600, color: const Color(0xFF30343A)),
                            ),
                          ],
                          if (r.type == RecordType.fault) ...[
                            const SizedBox(height: 2),
                            Text(
                              r.description,
                              style: TextStyle(fontSize: bodySize - 1, color: const Color(0xFF30343A)),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              );
            }),
        ],
      ),
    );
  }
}

class ArchivePage extends StatefulWidget {
  const ArchivePage({super.key});
  @override
  State<ArchivePage> createState() => _ArchivePageState();
}

class _ArchivePageState extends State<ArchivePage> {
  List<WorkItem> archived = [];
  @override
  void initState() { super.initState(); load(); }
  Future<void> load() async {
    final list = await AppDb.instance.all(archived: true);
    if (mounted) setState(() => archived = list);
  }
  @override
  Widget build(BuildContext context) {
    final grouped = <String, List<WorkItem>>{};
    for (final item in archived) {
      final date = item.completedAt ?? item.createdAt;
      final key = DateFormat('yyyy-MM-dd').format(date);
      grouped.putIfAbsent(key, () => []).add(item);
    }
    final keys = grouped.keys.toList()..sort((a,b) => b.compareTo(a));
    return Scaffold(appBar: AppBar(title: const Text('Arşiv')), body: archived.isEmpty
      ? const Center(child: Text('Arşiv boş'))
      : ListView(padding: const EdgeInsets.all(12), children: [
          for (final key in keys) Card(color: Colors.white, child: ExpansionTile(
            leading: const Icon(Icons.calendar_month, color: Color(0xFF8B6A2D)),
            title: Text(DateFormat('dd.MM.yyyy').format(DateTime.parse(key)), style: const TextStyle(fontWeight: FontWeight.bold)),
            subtitle: Text('${grouped[key]!.length} tamamlanan kayıt'),
            children: [
              Padding(padding: const EdgeInsets.fromLTRB(14, 0, 14, 10), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('Günlük rapor özeti', style: TextStyle(fontWeight: FontWeight.w800, color: Color(0xFF278365))),
                const Divider(),
                for (final item in grouped[key]!) Container(width: double.infinity, margin: const EdgeInsets.only(bottom: 8), padding: const EdgeInsets.all(10), decoration: BoxDecoration(color: const Color(0xFFF7F8FA), border: Border.all(color: const Color(0xFFD9DEE5)), borderRadius: BorderRadius.circular(9)), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  if (item.title.isNotEmpty && item.title != 'Tamamlanan İş') Text('${item.title} Arızası', style: const TextStyle(fontWeight: FontWeight.bold)),
                  Text(item.description),
                  if (item.location.isNotEmpty) Text('Konum: ${item.location}', style: const TextStyle(color: Colors.black54, fontSize: 12)),
                  Text('Kayıt: ${DateFormat('dd.MM.yyyy HH:mm').format(item.createdAt)}  ·  Tamamlandı: ${DateFormat('dd.MM.yyyy HH:mm').format(item.completedAt ?? item.createdAt)}', style: const TextStyle(color: Colors.black54, fontSize: 11)),
                ])),
              ])),
            ],
          )),
        ]));
  }
}

class TrashPage extends StatefulWidget {
  const TrashPage({super.key});
  @override
  State<TrashPage> createState() => _TrashPageState();
}

class _TrashPageState extends State<TrashPage> {
  List<WorkItem> deleted = [];
  @override
  void initState() { super.initState(); load(); }
  Future<void> load() async { final list = await AppDb.instance.all(deleted: true); if (mounted) setState(() => deleted = list); }
  Future<void> restore(WorkItem item) async { await AppDb.instance.restore(item.id!); await load(); }
  @override
  Widget build(BuildContext context) => Scaffold(appBar: AppBar(title: const Text('Çöp Kutusu')), body: deleted.isEmpty
    ? const Center(child: Text('Çöp kutusu boş'))
    : ListView(padding: const EdgeInsets.all(12), children: deleted.map((item) => Card(color: Colors.white, child: ListTile(
      title: Text(item.title.isNotEmpty && item.title != 'Tamamlanan İş' ? item.title : item.description, maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: Text('${item.type.label} · ${DateFormat('dd.MM.yyyy').format(item.createdAt)}'),
      trailing: IconButton(tooltip: 'Geri yükle', icon: const Icon(Icons.restore, color: Color(0xFF278365)), onPressed: () => restore(item)),
      onTap: () => showDialog<void>(context: context, builder: (_) => AlertDialog(title: const Text('Kayıt detayı'), content: Text('${item.title}\n${item.description}\n${item.location}'), actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Kapat'))])),
    ))).toList()));
}
