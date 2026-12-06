import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:screenshot/screenshot.dart';
import 'package:share_plus/share_plus.dart';
import 'package:sqflite/sqflite.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AppDb.instance.database;
  runApp(const AtolyeTakipApp());
}

class AtolyeTakipApp extends StatelessWidget {
  const AtolyeTakipApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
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
  final DateTime createdAt;
  final DateTime? completedAt;
  final bool archived;

  const WorkItem({
    this.id,
    required this.type,
    required this.title,
    required this.description,
    this.location = '',
    required this.createdAt,
    this.completedAt,
    this.archived = false,
  });

  Map<String, Object?> toMap() => {
    'id': id,
    'type': type.name,
    'title': title,
    'description': description,
    'location': location,
    'created_at': createdAt.toIso8601String(),
    'completed_at': completedAt?.toIso8601String(),
    'archived': archived ? 1 : 0,
  };

  factory WorkItem.fromMap(Map<String, Object?> map) => WorkItem(
    id: map['id'] as int,
    type: RecordType.values.firstWhere((e) => e.name == map['type']),
    title: map['title'] as String,
    description: map['description'] as String,
    location: (map['location'] as String?) ?? '',
    createdAt: DateTime.parse(map['created_at'] as String),
    completedAt: map['completed_at'] == null
        ? null : DateTime.parse(map['completed_at'] as String),
    archived: (map['archived'] as int? ?? 0) == 1,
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
      version: 1,
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE work_items (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            type TEXT NOT NULL,
            title TEXT NOT NULL,
            description TEXT NOT NULL,
            location TEXT NOT NULL DEFAULT '',
            created_at TEXT NOT NULL,
            completed_at TEXT,
            archived INTEGER NOT NULL DEFAULT 0
          )
        ''');
      },
    );
    return _db!;
  }

  Future<List<WorkItem>> all({bool archived = false}) async {
    final db = await database;
    final rows = await db.query(
      'work_items',
      where: 'archived = ?',
      whereArgs: [archived ? 1 : 0],
      orderBy: 'created_at DESC, id DESC',
    );
    return rows.map(WorkItem.fromMap).toList();
  }

  Future<void> save(WorkItem item) async {
    final db = await database;
    if (item.id == null) {
      await db.insert('work_items', item.toMap()..remove('id'));
    } else {
      await db.update('work_items', item.toMap()..remove('id'),
          where: 'id = ?', whereArgs: [item.id]);
    }
  }

  Future<void> delete(int id) async {
    final db = await database;
    await db.delete('work_items', where: 'id = ?', whereArgs: [id]);
  }

  Future<void> complete(WorkItem item) async {
    final db = await database;
    await db.update('work_items', {
      'type': RecordType.completed.name,
      'completed_at': DateTime.now().toIso8601String(),
    }, where: 'id = ?', whereArgs: [item.id]);
  }

  Future<void> archiveBeforeToday() async {
    final db = await database;
    final today = DateTime.now();
    final midnight = DateTime(today.year, today.month, today.day).toIso8601String();
    await db.update('work_items', {'archived': 1},
      where: 'type = ? AND created_at < ?',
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
        if (item.type == RecordType.fault || item.type == RecordType.pending)
          ListTile(leading: const Icon(Icons.check_circle_outline), title: const Text('Tamamlandı olarak işaretle'),
            onTap: () async { Navigator.pop(sheetContext); await AppDb.instance.complete(item); refresh(); }),
        ListTile(leading: const Icon(Icons.delete_outline, color: Colors.red), title: const Text('Sil'),
          onTap: () async { Navigator.pop(sheetContext); await AppDb.instance.delete(item.id!); refresh(); }),
      ]));
    });
  }

  Future<void> createJpgReport() async {
    final reportItems = items.where((e) =>
      e.type == RecordType.fault || e.type == RecordType.pending || e.type == RecordType.completed).toList();
    final image = await screenshotController.captureFromWidget(
      Material(
        color: const Color(0xFFF4F7FA),
        child: SizedBox(
          width: 900,
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _ReportSection(title: 'AÇIK ARIZALAR', color: const Color(0xFFB18432),
                  icon: Icons.pending_actions, records: reportItems.where((e) => e.type == RecordType.fault).toList()),
                const SizedBox(height: 18),
                _ReportSection(title: 'TAMAMLANAN İŞLER', color: const Color(0xFF278365),
                  icon: Icons.check_circle_outline, records: reportItems.where((e) => e.type == RecordType.completed).toList()),
                const SizedBox(height: 18),
                _ReportSection(title: 'BEKLEYEN İŞLER', color: const Color(0xFFB18432),
                  icon: Icons.pending_actions, records: reportItems.where((e) => e.type == RecordType.pending).toList()),
                const SizedBox(height: 18),
                Align(alignment: Alignment.centerRight, child: Text(DateFormat('dd.MM.yyyy').format(DateTime.now()),
                  style: const TextStyle(fontSize: 22, color: Colors.grey))),
              ],
            ),
          ),
        ),
      ),
      pixelRatio: 2,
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
        title: const Text('Atölye Takip', style: TextStyle(fontWeight: FontWeight.w800)),
        actions: [
          IconButton(tooltip: 'JPG raporu paylaş', onPressed: createJpgReport,
            icon: const Icon(Icons.image_outlined)),
          IconButton(tooltip: 'Arşiv', onPressed: () => Navigator.push(context,
            MaterialPageRoute(builder: (_) => const ArchivePage())).then((_) => refresh()),
            icon: const Icon(Icons.archive_outlined)),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: refresh,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
          children: [
            _HomeCard(title: 'AÇIK ARIZALAR', count: byType(RecordType.fault).length,
              color: const Color(0xFFB18432), icon: Icons.pending_actions,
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
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => showModalBottomSheet<void>(context: context, builder: (ctx) =>
          SafeArea(child: Wrap(children: [
            for (final t in RecordType.values)
              ListTile(leading: Icon(_typeIcon(t)), title: Text('${t.label} ekle'),
                onTap: () { Navigator.pop(ctx); add(t); }),
          ]))),
        icon: const Icon(Icons.add), label: const Text('Yeni kayıt'),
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
            Expanded(child: Text(title, style: TextStyle(color: color, fontSize: 19, fontWeight: FontWeight.w800))),
            Text('$count', style: TextStyle(color: color, fontSize: 30, fontWeight: FontWeight.w900)),
            IconButton(onPressed: onAdd, icon: Icon(Icons.add_circle_outline, color: color)),
          ]),
          const Divider(height: 14),
          if (items.isEmpty)
            const Padding(padding: EdgeInsets.symmetric(vertical: 10),
              child: Text('Henüz kayıt yok', style: TextStyle(color: Colors.black45)))
          else
            ...items.take(8).map((item) => GestureDetector(
              onLongPress: () => onLongPress(item),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 7),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(item.title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                  if (item.type == RecordType.fault) ...[
                    const SizedBox(height: 4),
                    Row(children: [
                      Expanded(child: Text(item.description, maxLines: 2, overflow: TextOverflow.ellipsis)),
                    ]),
                  ] else
                    Text(item.description, maxLines: 2, overflow: TextOverflow.ellipsis),
                ]),
              ),
            )),
          if (items.length > 8)
            Text('+ ${items.length - 8} kayıt daha', style: const TextStyle(color: Colors.black45)),
          Align(alignment: Alignment.centerRight, child: TextButton(onPressed: onAdd, child: const Text('Kayıt ekle'))),
        ]),
      ),
    );
  }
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

  @override
  void initState() {
    super.initState();
    title = TextEditingController(text: widget.item?.title ?? '');
    description = TextEditingController(text: widget.item?.description ?? '');
    location = TextEditingController(text: widget.item?.location ?? '');
    createdAt = widget.item?.createdAt ?? DateTime.now();
  }

  @override
  void dispose() {
    title.dispose(); description.dispose(); location.dispose(); super.dispose();
  }

  Future<void> chooseDate() async {
    final picked = await showDatePicker(context: context, initialDate: createdAt,
      firstDate: DateTime(2020), lastDate: DateTime(2100));
    if (picked != null) setState(() => createdAt = DateTime(picked.year, picked.month, picked.day));
  }

  Future<void> save() async {
    if (!formKey.currentState!.validate()) return;
    final item = WorkItem(
      id: widget.item?.id,
      type: widget.type,
      title: title.text.trim(),
      description: description.text.trim(),
      location: widget.type == RecordType.fault ? location.text.trim() : '',
      createdAt: createdAt,
      completedAt: widget.item?.completedAt,
      archived: widget.item?.archived ?? false,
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
          TextFormField(controller: title, decoration: InputDecoration(labelText: isNote ? 'Not başlığı' : 'Başlık / Ekipman'),
            validator: (v) => (v == null || v.trim().isEmpty) ? 'Bu alan zorunludur' : null),
          const SizedBox(height: 14),
          TextFormField(controller: description, minLines: 3, maxLines: 6,
            decoration: const InputDecoration(labelText: 'Açıklama')),
          if (isFault) ...[
            const SizedBox(height: 14),
            TextFormField(controller: location, decoration: const InputDecoration(labelText: 'Konum / Park yeri')),
            const SizedBox(height: 14),
            OutlinedButton.icon(onPressed: chooseDate,
              icon: const Icon(Icons.calendar_today), label: Text('Oluşturulma tarihi: ${DateFormat('dd.MM.yyyy').format(createdAt)}')),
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
  const _ReportSection({required this.title, required this.color, required this.icon, required this.records});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(22, 18, 22, 18),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(24),
        border: Border.all(color: color.withValues(alpha: .2), width: 1.5)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(icon, color: color, size: 30),
          const SizedBox(width: 12),
          Expanded(child: Text(title, style: TextStyle(color: color, fontSize: 25, fontWeight: FontWeight.w900))),
          Text('${records.length}', style: TextStyle(color: color, fontSize: 38, fontWeight: FontWeight.w900)),
        ]),
        const Divider(height: 26, thickness: 1.4),
        if (records.isEmpty)
          const Text('Kayıt yok', style: TextStyle(fontSize: 19, color: Colors.black45))
        else
          ...records.map((r) => Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (r.type == RecordType.fault)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(
                      flex: 5,
                      child: Text(r.title, maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 23, fontWeight: FontWeight.w900, color: Color(0xFF202124))),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      flex: 5,
                      child: Text(
                        '${r.location.isEmpty ? '' : '${r.location}  ·  '}${DateFormat('dd.MM.yyyy').format(r.createdAt)}',
                        maxLines: 1, softWrap: false, overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.right,
                        style: const TextStyle(fontSize: 15, color: Color(0xFF858585)),
                      ),
                    ),
                  ],
                )
              else
                Text(r.title, style: const TextStyle(fontSize: 23, fontWeight: FontWeight.w900)),
              const SizedBox(height: 4),
              Text(r.description, style: const TextStyle(fontSize: 19, color: Color(0xFF30343A))),
            ]),
          )),
      ]),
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
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Arşiv')),
    body: ListView(padding: const EdgeInsets.all(16), children: [
      FilledButton.icon(onPressed: () async { await AppDb.instance.archiveBeforeToday(); await load(); },
        icon: const Icon(Icons.archive), label: const Text('Eski tamamlanan işleri arşivle')),
      const SizedBox(height: 12),
      ...archived.map((item) => Card(child: ListTile(
        title: Text(item.title, style: const TextStyle(fontWeight: FontWeight.bold)),
        subtitle: Text(item.description),
        trailing: Text(DateFormat('dd.MM.yy').format(item.createdAt)),
      ))),
      if (archived.isEmpty) const Center(child: Padding(padding: EdgeInsets.all(30), child: Text('Arşiv boş'))),
    ]),
  );
}
