import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' show sqfliteFfiInit, databaseFactoryFfi;
import 'package:uuid/uuid.dart';

import 'models.dart';

/// Offline-first SQLite database with row-level UUIDs, updated_at, and soft deletes
/// so it can seamlessly sync with Supabase Postgres later without JSON-blob conflicts.
class LocalDb {
  static Database? _db;
  static const _uuid = Uuid();

  static Database get db {
    final instance = _db;
    if (instance == null) {
      throw StateError('LocalDb.init() must be called before using LocalDb.db');
    }
    return instance;
  }

  static Future<void> init() async {
    if (_db != null) return;

    // Crucial fix for Windows desktop (prevents blank screen crash seen in Mawgood Prof!)
    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
    }

    final dir = await getApplicationSupportDirectory();
    await Directory(dir.path).create(recursive: true);
    final dbPath = p.join(dir.path, 'sajjil.db');

    _db = await openDatabase(
      dbPath,
      version: 1,
      onCreate: (d, _) async {
        await d.execute('CREATE TABLE kv (k TEXT PRIMARY KEY, v TEXT NOT NULL)');
        await d.execute('''
          CREATE TABLE universities (
            id TEXT PRIMARY KEY,
            name TEXT NOT NULL,
            updated_at INTEGER NOT NULL,
            deleted INTEGER NOT NULL DEFAULT 0
          )
        ''');
        await d.execute('''
          CREATE TABLE subjects (
            id TEXT PRIMARY KEY,
            university_id TEXT NOT NULL,
            name TEXT NOT NULL,
            code TEXT NOT NULL,
            updated_at INTEGER NOT NULL,
            deleted INTEGER NOT NULL DEFAULT 0
          )
        ''');
        await d.execute('''
          CREATE TABLE students (
            subject_id TEXT NOT NULL,
            student_id TEXT NOT NULL,
            name TEXT NOT NULL,
            bound_device_tag TEXT NOT NULL DEFAULT '',
            updated_at INTEGER NOT NULL,
            deleted INTEGER NOT NULL DEFAULT 0,
            PRIMARY KEY (subject_id, student_id)
          )
        ''');
        await d.execute('''
          CREATE TABLE sessions (
            id TEXT PRIMARY KEY,
            subject_id TEXT NOT NULL,
            code TEXT NOT NULL,
            secret TEXT NOT NULL,
            started_at INTEGER NOT NULL,
            note TEXT NOT NULL DEFAULT '',
            updated_at INTEGER NOT NULL,
            deleted INTEGER NOT NULL DEFAULT 0
          )
        ''');
        await d.execute('''
          CREATE TABLE attendance (
            session_id TEXT NOT NULL,
            student_id TEXT NOT NULL,
            marked_at INTEGER NOT NULL,
            method TEXT NOT NULL,
            device_tag TEXT NOT NULL DEFAULT '',
            updated_at INTEGER NOT NULL,
            PRIMARY KEY (session_id, student_id)
          )
        ''');
        await d.execute('''
          CREATE TABLE adjustments (
            id TEXT PRIMARY KEY,
            subject_id TEXT NOT NULL,
            student_id TEXT NOT NULL,
            points INTEGER NOT NULL,
            reason TEXT NOT NULL DEFAULT '',
            created_at INTEGER NOT NULL,
            updated_at INTEGER NOT NULL,
            deleted INTEGER NOT NULL DEFAULT 0
          )
        ''');
        await d.execute('''
          CREATE TABLE student_courses (
            id TEXT PRIMARY KEY,
            name TEXT NOT NULL,
            hall TEXT NOT NULL DEFAULT '',
            day INTEGER NOT NULL DEFAULT -1,
            minutes INTEGER NOT NULL DEFAULT -1
          )
        ''');
        await d.execute('''
          CREATE TABLE student_history (
            id TEXT PRIMARY KEY,
            subject_name TEXT NOT NULL,
            lecture_code TEXT NOT NULL,
            method TEXT NOT NULL,
            checked_at INTEGER NOT NULL
          )
        ''');
        await d.execute('''
          CREATE TABLE student_excuses (
            id TEXT PRIMARY KEY,
            subject_name TEXT NOT NULL,
            details TEXT NOT NULL,
            status TEXT NOT NULL DEFAULT 'pending',
            created_at INTEGER NOT NULL
          )
        ''');
      },
    );
  }

  static int _now() => DateTime.now().millisecondsSinceEpoch;
  static String newId() => _uuid.v4();

  // ---- Key-Value Settings ----
  static Future<String?> getKv(String key) async {
    final rows = await db.query('kv', where: 'k = ?', whereArgs: [key]);
    if (rows.isEmpty) return null;
    return rows.first['v'] as String?;
  }

  static Future<void> setKv(String key, String value) async {
    await db.insert(
      'kv',
      {'k': key, 'v': value},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  static Future<void> removeKv(String key) async {
    await db.delete('kv', where: 'k = ?', whereArgs: [key]);
  }

  /// Persistent random UUID identifying this physical app install (for Device Binding).
  static Future<String> getOrCreateDeviceId() async {
    final existing = await getKv('device_id');
    if (existing != null && existing.isNotEmpty) return existing;
    final id = _uuid.v4();
    await setKv('device_id', id);
    return id;
  }

  // ---- Universities ----
  static Future<List<University>> getUniversities() async {
    final rows = await db.query(
      'universities',
      where: 'deleted = 0',
      orderBy: 'name COLLATE NOCASE',
    );
    return rows.map(University.fromMap).toList();
  }

  static Future<University> addUniversity(String name) async {
    final u = University(id: newId(), name: name.trim(), updatedAt: _now());
    await db.insert('universities', {
      'id': u.id,
      'name': u.name,
      'updated_at': u.updatedAt,
      'deleted': 0,
    });
    return u;
  }

  static Future<void> deleteUniversity(String id) async {
    final now = _now();
    await db.update('universities', {'deleted': 1, 'updated_at': now}, where: 'id = ?', whereArgs: [id]);
    await db.update('subjects', {'deleted': 1, 'updated_at': now}, where: 'university_id = ?', whereArgs: [id]);
  }

  // ---- Subjects ----
  static Future<List<Subject>> getSubjects(String universityId) async {
    final rows = await db.query(
      'subjects',
      where: 'university_id = ? AND deleted = 0',
      whereArgs: [universityId],
      orderBy: 'name COLLATE NOCASE',
    );
    return rows.map(Subject.fromMap).toList();
  }

  static Future<Subject> addSubject(String universityId, String name, String code) async {
    final s = Subject(
      id: newId(),
      universityId: universityId,
      name: name.trim(),
      code: code.trim().toUpperCase(),
      updatedAt: _now(),
    );
    await db.insert('subjects', {
      'id': s.id,
      'university_id': s.universityId,
      'name': s.name,
      'code': s.code,
      'updated_at': s.updatedAt,
      'deleted': 0,
    });
    return s;
  }

  static Future<void> deleteSubject(String id) async {
    await db.update('subjects', {'deleted': 1, 'updated_at': _now()}, where: 'id = ?', whereArgs: [id]);
  }

  // ---- Students ----
  static Future<List<StudentRecord>> getStudents(String subjectId) async {
    final rows = await db.query(
      'students',
      where: 'subject_id = ? AND deleted = 0',
      whereArgs: [subjectId],
      orderBy: 'name COLLATE NOCASE',
    );
    return rows.map(StudentRecord.fromMap).toList();
  }

  static Future<void> upsertStudent(String subjectId, String studentId, String name) async {
    await db.insert(
      'students',
      {
        'subject_id': subjectId,
        'student_id': studentId.trim(),
        'name': name.trim(),
        'bound_device_tag': '',
        'updated_at': _now(),
        'deleted': 0,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  static Future<void> bindDeviceTag(String subjectId, String studentId, String tag) async {
    await db.update(
      'students',
      {'bound_device_tag': tag, 'updated_at': _now()},
      where: 'subject_id = ? AND student_id = ?',
      whereArgs: [subjectId, studentId],
    );
  }

  static Future<void> deleteStudent(String subjectId, String studentId) async {
    await db.update(
      'students',
      {'deleted': 1, 'updated_at': _now()},
      where: 'subject_id = ? AND student_id = ?',
      whereArgs: [subjectId, studentId],
    );
  }

  // ---- Lecture Sessions ----
  static Future<List<LectureSession>> getSessions(String subjectId) async {
    final rows = await db.query(
      'sessions',
      where: 'subject_id = ? AND deleted = 0',
      whereArgs: [subjectId],
      orderBy: 'started_at DESC',
    );
    return rows.map(LectureSession.fromMap).toList();
  }

  static Future<LectureSession> createSession({
    required String subjectId,
    required String code,
    required String secret,
  }) async {
    final now = _now();
    final s = LectureSession(
      id: newId(),
      subjectId: subjectId,
      code: code,
      secret: secret,
      startedAt: now,
      updatedAt: now,
    );
    await db.insert('sessions', {
      'id': s.id,
      'subject_id': s.subjectId,
      'code': s.code,
      'secret': s.secret,
      'started_at': s.startedAt,
      'note': '',
      'updated_at': s.updatedAt,
      'deleted': 0,
    });
    return s;
  }

  static Future<void> updateSessionNote(String sessionId, String note) async {
    await db.update(
      'sessions',
      {'note': note.trim(), 'updated_at': _now()},
      where: 'id = ?',
      whereArgs: [sessionId],
    );
  }

  static Future<void> deleteSession(String sessionId) async {
    await db.update('sessions', {'deleted': 1, 'updated_at': _now()}, where: 'id = ?', whereArgs: [sessionId]);
  }

  // ---- Attendance ----
  static Future<List<AttendanceEntry>> getAttendance(String sessionId) async {
    final rows = await db.query(
      'attendance',
      where: 'session_id = ?',
      whereArgs: [sessionId],
      orderBy: 'marked_at DESC',
    );
    return rows.map(AttendanceEntry.fromMap).toList();
  }

  static Future<void> markPresent({
    required String sessionId,
    required String studentId,
    required String method,
    String deviceTag = '',
  }) async {
    final now = _now();
    await db.insert(
      'attendance',
      {
        'session_id': sessionId,
        'student_id': studentId,
        'marked_at': now,
        'method': method,
        'device_tag': deviceTag,
        'updated_at': now,
      },
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
  }

  static Future<void> unmarkPresent(String sessionId, String studentId) async {
    await db.delete(
      'attendance',
      where: 'session_id = ? AND student_id = ?',
      whereArgs: [sessionId, studentId],
    );
  }

  static Future<Map<String, int>> getPresentCounts(String subjectId) async {
    final rows = await db.rawQuery('''
      SELECT a.student_id, COUNT(*) AS cnt
      FROM attendance a
      JOIN sessions s ON s.id = a.session_id
      WHERE s.subject_id = ? AND s.deleted = 0
      GROUP BY a.student_id
    ''', [subjectId]);
    final map = <String, int>{};
    for (final r in rows) {
      map[r['student_id'] as String] = (r['cnt'] as int?) ?? 0;
    }
    return map;
  }

  // ---- Bonus / Minus Adjustments ----
  static Future<void> addAdjustment({
    required String subjectId,
    required String studentId,
    required int points,
    String reason = '',
  }) async {
    final now = _now();
    await db.insert('adjustments', {
      'id': newId(),
      'subject_id': subjectId,
      'student_id': studentId,
      'points': points,
      'reason': reason.trim(),
      'created_at': now,
      'updated_at': now,
      'deleted': 0,
    });
  }

  static Future<Map<String, int>> getAdjustmentTotals(String subjectId) async {
    final rows = await db.rawQuery('''
      SELECT student_id, SUM(points) AS total
      FROM adjustments
      WHERE subject_id = ? AND deleted = 0
      GROUP BY student_id
    ''', [subjectId]);
    final map = <String, int>{};
    for (final r in rows) {
      map[r['student_id'] as String] = (r['total'] as int?) ?? 0;
    }
    return map;
  }

  // ---- Student Planner / History / Excuses ----
  static Future<List<StudentCourse>> getStudentCourses() async {
    final rows = await db.query('student_courses', orderBy: 'day, minutes, name COLLATE NOCASE');
    return rows.map(StudentCourse.fromMap).toList();
  }

  static Future<void> addStudentCourse(String name, String hall, int day, int minutes) async {
    await db.insert('student_courses', {
      'id': newId(),
      'name': name.trim(),
      'hall': hall.trim(),
      'day': day,
      'minutes': minutes,
    });
  }

  static Future<void> deleteStudentCourse(String id) async {
    await db.delete('student_courses', where: 'id = ?', whereArgs: [id]);
  }

  static Future<List<StudentHistoryItem>> getStudentHistory() async {
    final rows = await db.query('student_history', orderBy: 'checked_at DESC');
    return rows.map(StudentHistoryItem.fromMap).toList();
  }

  static Future<void> addStudentHistory(String subjectName, String code, String method) async {
    await db.insert('student_history', {
      'id': newId(),
      'subject_name': subjectName,
      'lecture_code': code,
      'method': method,
      'checked_at': _now(),
    });
  }

  static Future<List<StudentExcuse>> getExcuses() async {
    final rows = await db.query('student_excuses', orderBy: 'created_at DESC');
    return rows.map(StudentExcuse.fromMap).toList();
  }

  static Future<void> addExcuse(String subjectName, String details) async {
    await db.insert('student_excuses', {
      'id': newId(),
      'subject_name': subjectName.trim(),
      'details': details.trim(),
      'status': 'pending',
      'created_at': _now(),
    });
  }
}
