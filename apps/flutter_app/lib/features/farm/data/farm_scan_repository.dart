import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../domain/farm_models.dart';
import 'farm_csv.dart';

abstract class FarmScanRepository {
  Future<FarmScan> insert(FarmScan scan);
  Future<void> update(FarmScan scan);
  Future<void> delete(int id);
  Future<List<FarmScan>> query(FarmHistoryFilter filter);
  Future<List<FarmScan>> all();
  Future<FarmScan?> latest();

  Future<List<FarmProfile>> listFarms();
  Future<FarmProfile> upsertFarm(FarmProfile farm);
  Future<void> deleteFarm(int id);

  Future<List<FarmEvent>> listEvents({String? farmName});
  Future<FarmEvent> insertEvent(FarmEvent event);
  Future<void> deleteEvent(int id);

  Future<void> close();
}

class SqliteFarmScanRepository implements FarmScanRepository {
  SqliteFarmScanRepository({
    DatabaseFactory? factory,
    String? dbPath,
  })  : _factory = factory ?? databaseFactory,
        _dbPath = dbPath;

  final DatabaseFactory _factory;
  String? _dbPath;
  Database? _db;

  Future<Database> get _database async {
    if (_db != null) return _db!;
    final path = _dbPath ?? p.join(await getDatabasesPath(), 'farm_scans.db');
    _db = await _factory.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 2,
        onCreate: (db, version) async {
          await db.execute('''
            CREATE TABLE farm_scans (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              created_at INTEGER NOT NULL,
              farm_name TEXT NOT NULL,
              sheep INTEGER NOT NULL DEFAULT 0,
              cows INTEGER NOT NULL DEFAULT 0,
              hens INTEGER NOT NULL DEFAULT 0,
              people INTEGER NOT NULL DEFAULT 0,
              notes TEXT,
              thumbnail_path TEXT,
              location_label TEXT,
              c_sheep REAL NOT NULL DEFAULT 0,
              c_cows REAL NOT NULL DEFAULT 0,
              c_hens REAL NOT NULL DEFAULT 0,
              c_people REAL NOT NULL DEFAULT 0
            )
          ''');
          await db.execute(
            'CREATE INDEX idx_farm_scans_created_at ON farm_scans(created_at)',
          );
          await db.execute(
            'CREATE INDEX idx_farm_scans_farm_name ON farm_scans(farm_name)',
          );
          await db.execute('''
            CREATE TABLE farms (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              name TEXT NOT NULL UNIQUE,
              location_label TEXT,
              notes TEXT,
              created_at INTEGER NOT NULL,
              animal_types TEXT
            )
          ''');
          await db.execute('''
            CREATE TABLE farm_events (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              farm_name TEXT NOT NULL,
              event_type TEXT NOT NULL,
              event_date INTEGER NOT NULL,
              count INTEGER,
              notes TEXT
            )
          ''');
          await db.execute(
            'CREATE INDEX idx_farm_events_farm ON farm_events(farm_name)',
          );
        },
        onUpgrade: (db, oldVersion, newVersion) async {
          if (oldVersion < 2) {
            await db.execute('''
              CREATE TABLE IF NOT EXISTS farms (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                name TEXT NOT NULL UNIQUE,
                location_label TEXT,
                notes TEXT,
                created_at INTEGER NOT NULL,
                animal_types TEXT
              )
            ''');
            await db.execute('''
              CREATE TABLE IF NOT EXISTS farm_events (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                farm_name TEXT NOT NULL,
                event_type TEXT NOT NULL,
                event_date INTEGER NOT NULL,
                count INTEGER,
                notes TEXT
              )
            ''');
          }
        },
      ),
    );
    return _db!;
  }

  static const Map<FarmClass, String> _confColumn = {
    FarmClass.sheep: 'c_sheep',
    FarmClass.cows: 'c_cows',
    FarmClass.hens: 'c_hens',
    FarmClass.people: 'c_people',
  };

  Map<String, Object?> _toRow(FarmScan scan) {
    return {
      'id': scan.id,
      'created_at': scan.createdAt.millisecondsSinceEpoch,
      'farm_name': scan.farmName,
      'sheep': scan.counts.sheep,
      'cows': scan.counts.cows,
      'hens': scan.counts.hens,
      'people': scan.counts.people,
      'notes': scan.notes,
      'thumbnail_path': scan.thumbnailPath,
      'location_label': scan.locationLabel,
      'c_sheep': scan.confidences[FarmClass.sheep] ?? 0.0,
      'c_cows': scan.confidences[FarmClass.cows] ?? 0.0,
      'c_hens': scan.confidences[FarmClass.hens] ?? 0.0,
      'c_people': scan.confidences[FarmClass.people] ?? 0.0,
    };
  }

  FarmScan _fromRow(Map<String, Object?> row) {
    return FarmScan(
      id: (row['id'] as num).toInt(),
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        (row['created_at'] as num).toInt(),
      ),
      farmName: row['farm_name'] as String,
      counts: FarmCounts(
        sheep: (row['sheep'] as num).toInt(),
        cows: (row['cows'] as num).toInt(),
        hens: (row['hens'] as num).toInt(),
        people: (row['people'] as num).toInt(),
      ),
      notes: row['notes'] as String?,
      thumbnailPath: row['thumbnail_path'] as String?,
      locationLabel: row['location_label'] as String?,
      confidences: {
        for (final farmClass in FarmClass.values)
          farmClass: (row[_confColumn[farmClass]!] as num).toDouble(),
      },
    );
  }

  @override
  Future<FarmScan> insert(FarmScan scan) async {
    final db = await _database;
    final id = await db.insert('farm_scans', _toRow(scan));
    return scan.copyWith(id: id);
  }

  @override
  Future<void> update(FarmScan scan) async {
    if (scan.id == null) {
      throw ArgumentError('FarmScan.id is required for update');
    }
    final db = await _database;
    await db.update(
      'farm_scans',
      _toRow(scan),
      where: 'id = ?',
      whereArgs: [scan.id],
    );
  }

  @override
  Future<void> delete(int id) async {
    final db = await _database;
    await db.delete('farm_scans', where: 'id = ?', whereArgs: [id]);
  }

  @override
  Future<List<FarmScan>> query(FarmHistoryFilter filter) async {
    final db = await _database;
    final where = <String>[];
    final args = <Object?>[];
    if (filter.farmName != null && filter.farmName!.trim().isNotEmpty) {
      where.add('LOWER(farm_name) = LOWER(?)');
      args.add(filter.farmName!.trim());
    }
    if (filter.from != null) {
      where.add('created_at >= ?');
      args.add(filter.from!.millisecondsSinceEpoch);
    }
    if (filter.to != null) {
      where.add('created_at < ?');
      args.add(filter.to!.millisecondsSinceEpoch);
    }
    if (filter.farmClass != null) {
      final column = filter.farmClass!.dbColumn;
      where.add('$column > 0');
    }
    final rows = await db.query(
      'farm_scans',
      where: where.isEmpty ? null : where.join(' AND '),
      whereArgs: args.isEmpty ? null : args,
      orderBy: 'created_at DESC',
    );
    return rows.map(_fromRow).toList(growable: false);
  }

  @override
  Future<List<FarmScan>> all() => query(const FarmHistoryFilter());

  @override
  Future<FarmScan?> latest() async {
    final rows = await query(const FarmHistoryFilter());
    return rows.isEmpty ? null : rows.first;
  }

  @override
  Future<List<FarmProfile>> listFarms() async {
    final db = await _database;
    final rows = await db.query('farms', orderBy: 'name ASC');
    return rows.map(_farmProfileFromRow).toList(growable: false);
  }

  @override
  Future<FarmProfile> upsertFarm(FarmProfile farm) async {
    final db = await _database;
    if (farm.id == null) {
      final id = await db.insert(
        'farms',
        _farmProfileToRow(farm),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      return farm.copyWith(id: id);
    }
    await db.update('farms', _farmProfileToRow(farm),
        where: 'id = ?', whereArgs: [farm.id]);
    return farm;
  }

  @override
  Future<void> deleteFarm(int id) async {
    final db = await _database;
    await db.delete('farms', where: 'id = ?', whereArgs: [id]);
  }

  @override
  Future<List<FarmEvent>> listEvents({String? farmName}) async {
    final db = await _database;
    final rows = await db.query(
      'farm_events',
      where: farmName == null ? null : 'farm_name = ?',
      whereArgs: farmName == null ? null : [farmName],
      orderBy: 'event_date DESC',
    );
    return rows.map(_farmEventFromRow).toList(growable: false);
  }

  @override
  Future<FarmEvent> insertEvent(FarmEvent event) async {
    final db = await _database;
    final id = await db.insert('farm_events', _farmEventToRow(event));
    return event.copyWith(id: id);
  }

  @override
  Future<void> deleteEvent(int id) async {
    final db = await _database;
    await db.delete('farm_events', where: 'id = ?', whereArgs: [id]);
  }

  Map<String, Object?> _farmProfileToRow(FarmProfile f) => {
        'id': f.id,
        'name': f.name,
        'location_label': f.locationLabel,
        'notes': f.notes,
        'created_at': f.createdAt.millisecondsSinceEpoch,
        'animal_types': f.animalTypes.join(','),
      };

  FarmProfile _farmProfileFromRow(Map<String, Object?> row) => FarmProfile(
        id: (row['id'] as num).toInt(),
        name: row['name'] as String,
        locationLabel: row['location_label'] as String?,
        notes: row['notes'] as String?,
        createdAt: DateTime.fromMillisecondsSinceEpoch(
          (row['created_at'] as num).toInt(),
        ),
        animalTypes: (row['animal_types'] as String?)
                ?.split(',')
                .where((s) => s.trim().isNotEmpty)
                .toList() ??
            const [],
      );

  Map<String, Object?> _farmEventToRow(FarmEvent e) => {
        'id': e.id,
        'farm_name': e.farmName,
        'event_type': e.type.name,
        'event_date': e.date.millisecondsSinceEpoch,
        'count': e.count,
        'notes': e.notes,
      };

  FarmEvent _farmEventFromRow(Map<String, Object?> row) => FarmEvent(
        id: (row['id'] as num).toInt(),
        farmName: row['farm_name'] as String,
        type: FarmEventType.fromName(row['event_type'] as String),
        date: DateTime.fromMillisecondsSinceEpoch(
          (row['event_date'] as num).toInt(),
        ),
        count: (row['count'] as num?)?.toInt(),
        notes: row['notes'] as String?,
      );

  @override
  Future<void> close() async {
    await _db?.close();
    _db = null;
  }
}

class InMemoryFarmScanRepository implements FarmScanRepository {
  InMemoryFarmScanRepository({List<FarmScan>? seed})
      : _scans = List<FarmScan>.from(seed ?? const []);

  final List<FarmScan> _scans;
  int _nextId = 1;

  bool _matches(FarmScan scan, FarmHistoryFilter filter) {
    if (filter.farmName != null && filter.farmName!.trim().isNotEmpty) {
      if (scan.farmName.toLowerCase() != filter.farmName!.trim().toLowerCase()) {
        return false;
      }
    }
    if (filter.from != null && scan.createdAt.isBefore(filter.from!)) {
      return false;
    }
    if (filter.to != null && !scan.createdAt.isBefore(filter.to!)) {
      return false;
    }
    if (filter.farmClass != null && scan.counts.of(filter.farmClass!) <= 0) {
      return false;
    }
    return true;
  }

  @override
  Future<FarmScan> insert(FarmScan scan) async {
    final withId = scan.copyWith(id: scan.id ?? _nextId++);
    if (scan.id != null && scan.id! >= _nextId) {
      _nextId = scan.id! + 1;
    }
    _scans.add(withId);
    return withId;
  }

  @override
  Future<void> update(FarmScan scan) async {
    if (scan.id == null) throw ArgumentError('id required');
    final index = _scans.indexWhere((s) => s.id == scan.id);
    if (index >= 0) _scans[index] = scan;
  }

  @override
  Future<void> delete(int id) async {
    _scans.removeWhere((s) => s.id == id);
  }

  @override
  Future<List<FarmScan>> query(FarmHistoryFilter filter) async {
    final result = _scans.where((s) => _matches(s, filter)).toList();
    result.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return result;
  }

  @override
  Future<List<FarmScan>> all() => query(const FarmHistoryFilter());

  @override
  Future<FarmScan?> latest() async {
    final rows = await all();
    return rows.isEmpty ? null : rows.first;
  }

  final List<FarmProfile> _farms = [];
  int _nextFarmId = 1;
  final List<FarmEvent> _events = [];
  int _nextEventId = 1;

  @override
  Future<List<FarmProfile>> listFarms() async {
    final result = List<FarmProfile>.from(_farms)
      ..sort((a, b) => a.name.compareTo(b.name));
    return result;
  }

  @override
  Future<FarmProfile> upsertFarm(FarmProfile farm) async {
    if (farm.id == null) {
      final withId = farm.copyWith(id: _nextFarmId++);
      _farms.add(withId);
      return withId;
    }
    final idx = _farms.indexWhere((f) => f.id == farm.id);
    if (idx >= 0) _farms[idx] = farm;
    return farm;
  }

  @override
  Future<void> deleteFarm(int id) async {
    _farms.removeWhere((f) => f.id == id);
  }

  @override
  Future<List<FarmEvent>> listEvents({String? farmName}) async {
    final result = _events
        .where((e) => farmName == null || e.farmName == farmName)
        .toList()
      ..sort((a, b) => b.date.compareTo(a.date));
    return result;
  }

  @override
  Future<FarmEvent> insertEvent(FarmEvent event) async {
    final withId = event.copyWith(id: _nextEventId++);
    _events.add(withId);
    return withId;
  }

  @override
  Future<void> deleteEvent(int id) async {
    _events.removeWhere((e) => e.id == id);
  }

  @override
  Future<void> close() async {}
}

Future<String> exportFarmScansCsv({required List<FarmScan> scans}) async {
  final dir = await getApplicationDocumentsDirectory();
  final exportDir = p.join(dir.path, 'farm_exports');
  await Directory(exportDir).create(recursive: true);
  final stamp = DateTime.now().toIso8601String().replaceAll(':', '-');
  final file = File(p.join(exportDir, 'farm_scans_$stamp.csv'));
  await file.writeAsString(buildFarmScansCsv(scans));
  return file.path;
}
