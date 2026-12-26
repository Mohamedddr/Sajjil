import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' show sqfliteFfiInit, databaseFactoryFfi;
import 'package:uuid/uuid.dart';

import '../core/security.dart';
import '../core/signal_v2.dart';
import 'models.dart';

/// Offline-first SQLite database (v2) with row-level UUIDs, updated_at, soft deletes,
/// multi-round confirmation support, offline proof queue, and instant demo seeding.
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

    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
    }

    final dir = await getApplicationSupportDirectory();
    await Directory(dir.path).create(recursive: true);
    final dbPath = p.join(dir.path, 'sajjil.db');

    _db = await openDatabase(
      dbPath,
      version: 3,
      onConfigure: (d) async {
        // Prevents SQLITE_BUSY when Workmanager background isolate writes during foreground use
        await d.rawQuery('PRAGMA busy_timeout = 5000');
      },
      onCreate: (d, _) async {
        await _createBaseTables(d);
        await _ensureV3Schema(d);
      },
      onUpgrade: (d, oldVersion, newVersion) async {
        if (oldVersion < 2) {
          final cols = await d.rawQuery('PRAGMA table_info(sessions)');
          final names = cols.map((c) => c['name'] as String).toSet();
          if (!names.contains('mode')) {
            await d.execute("ALTER TABLE sessions ADD COLUMN mode TEXT NOT NULL DEFAULT 'br'");
          }
          if (!names.contains('max_hops')) {
            await d.execute('ALTER TABLE sessions ADD COLUMN max_hops INTEGER NOT NULL DEFAULT 2');
          }
          if (!names.contains('window_hours')) {
            await d.execute('ALTER TABLE sessions ADD COLUMN window_hours INTEGER NOT NULL DEFAULT 12');
          }
          if (!names.contains('parent_session_id')) {
            await d.execute("ALTER TABLE sessions ADD COLUMN parent_session_id TEXT NOT NULL DEFAULT ''");
          }
          if (!names.contains('round_number')) {
            await d.execute('ALTER TABLE sessions ADD COLUMN round_number INTEGER NOT NULL DEFAULT 1');
          }
          if (!names.contains('confirm_policy')) {
            await d.execute("ALTER TABLE sessions ADD COLUMN confirm_policy TEXT NOT NULL DEFAULT ''");
          }
        }
        if (oldVersion < 3) {
          await _ensureV3Schema(d);
        }
      },
    );
    await _ensureV3Schema(_db!);
    await LocalDbSignalV2.ensureV2Tables();
  }

  static Future<void> _ensureV3Schema(Database d) async {
    await d.execute('''
      CREATE TABLE IF NOT EXISTS sections (
        id TEXT PRIMARY KEY,
        subject_id TEXT NOT NULL,
        name TEXT NOT NULL,
        kind TEXT NOT NULL DEFAULT 'section',
        day_of_week INTEGER NOT NULL DEFAULT 0,
        start_time TEXT NOT NULL DEFAULT '09:00',
        end_time TEXT NOT NULL DEFAULT '11:00',
        room TEXT NOT NULL DEFAULT '',
        guest_policy TEXT NOT NULL DEFAULT 'allow_flag',
        updated_at INTEGER NOT NULL,
        deleted INTEGER NOT NULL DEFAULT 0
      )
    ''');
    Future<void> addCol(String table, String col, String def) async {
      final cols = await d.rawQuery('PRAGMA table_info($table)');
      final names = cols.map((c) => c['name'] as String).toSet();
      if (!names.contains(col)) {
        await d.execute('ALTER TABLE $table ADD COLUMN $col $def');
      }
    }
    await addCol('students', 'home_section_id', "TEXT NOT NULL DEFAULT ''");
    await addCol('sessions', 'section_id', "TEXT NOT NULL DEFAULT ''");
    await addCol('sessions', 'week_number', 'INTEGER NOT NULL DEFAULT 1');
    await addCol('sessions', 'title', "TEXT NOT NULL DEFAULT ''");
    await addCol('attendance', 'guest_from_section_id', "TEXT NOT NULL DEFAULT ''");
  }

  static Future<void> _createBaseTables(Database d) async {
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
        title TEXT NOT NULL DEFAULT '',
        secret TEXT NOT NULL,
        started_at INTEGER NOT NULL,
        note TEXT NOT NULL DEFAULT '',
        mode TEXT NOT NULL DEFAULT 'br',
        max_hops INTEGER NOT NULL DEFAULT 2,
        window_hours INTEGER NOT NULL DEFAULT 12,
        parent_session_id TEXT NOT NULL DEFAULT '',
        round_number INTEGER NOT NULL DEFAULT 1,
        confirm_policy TEXT NOT NULL DEFAULT '',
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

  static Future<void> renameUniversity(String id, String name) async {
    await db.update(
      'universities',
      {'name': name.trim(), 'updated_at': _now()},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  static Future<void> deleteUniversity(String id) async {
    final now = _now();
    await db.update('universities', {'deleted': 1, 'updated_at': now}, where: 'id = ?', whereArgs: [id]);
    final subRows = await db.query('subjects', columns: ['id'], where: 'university_id = ?', whereArgs: [id]);
    for (final r in subRows) {
      await deleteSubject('${r['id']}');
    }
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

  static Future<List<Subject>> getAllSubjects() async {
    final rows = await db.query(
      'subjects',
      where: 'deleted = 0',
      orderBy: 'updated_at DESC',
    );
    return rows.map(Subject.fromMap).toList();
  }

  static Future<Map<String, int>> getSubjectCountsByUniversity() async {
    final rows = await db.rawQuery('''
      SELECT sub.university_id, COUNT(*) AS cnt
      FROM subjects sub
      JOIN universities u ON u.id = sub.university_id
      WHERE sub.deleted = 0 AND u.deleted = 0
      GROUP BY sub.university_id
    ''');
    return {for (final r in rows) r['university_id'] as String: (r['cnt'] as int?) ?? 0};
  }

  static Future<Map<String, int>> getStudentCountsBySubject() async {
    final rows = await db.rawQuery('''
      SELECT st.subject_id, COUNT(*) AS cnt
      FROM students st
      JOIN subjects sub ON sub.id = st.subject_id
      JOIN universities u ON u.id = sub.university_id
      WHERE st.deleted = 0 AND sub.deleted = 0 AND u.deleted = 0
      GROUP BY st.subject_id
    ''');
    return {for (final r in rows) r['subject_id'] as String: (r['cnt'] as int?) ?? 0};
  }

  static Future<Map<String, int>> getSessionCountsBySubject() async {
    final rows = await db.rawQuery('''
      SELECT s.subject_id, COUNT(*) AS cnt
      FROM sessions s
      JOIN subjects sub ON sub.id = s.subject_id
      JOIN universities u ON u.id = sub.university_id
      WHERE s.deleted = 0 AND s.parent_session_id = '' AND sub.deleted = 0 AND u.deleted = 0
      GROUP BY s.subject_id
    ''');
    return {for (final r in rows) r['subject_id'] as String: (r['cnt'] as int?) ?? 0};
  }

  static Future<Map<String, int>> getSessionAttendanceCounts(String subjectId) async {
    final rows = await db.rawQuery('''
      SELECT a.session_id, COUNT(*) AS cnt
      FROM attendance a
      JOIN sessions s ON s.id = a.session_id
      WHERE s.subject_id = ? AND s.deleted = 0
      GROUP BY a.session_id
    ''', [subjectId]);
    return {for (final r in rows) r['session_id'] as String: (r['cnt'] as int?) ?? 0};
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

  static Future<void> renameSubject(String id, String name, String code) async {
    await db.update(
      'subjects',
      {'name': name.trim(), 'code': code.trim().toUpperCase(), 'updated_at': _now()},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  static Future<void> moveSubject(String subjectId, String targetUniversityId) async {
    await db.update(
      'subjects',
      {'university_id': targetUniversityId, 'updated_at': _now()},
      where: 'id = ?',
      whereArgs: [subjectId],
    );
  }

  static Future<void> deleteSubject(String id) async {
    final now = _now();
    await db.update('subjects', {'deleted': 1, 'updated_at': now}, where: 'id = ?', whereArgs: [id]);
    await db.update('students', {'deleted': 1, 'updated_at': now}, where: 'subject_id = ? AND deleted = 0', whereArgs: [id]);
    await db.update('sections', {'deleted': 1, 'updated_at': now}, where: 'subject_id = ? AND deleted = 0', whereArgs: [id]);
    await db.update('sessions', {'deleted': 1, 'updated_at': now}, where: 'subject_id = ? AND deleted = 0', whereArgs: [id]);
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

  /// Returns active students PLUS previously-enrolled students who attended [sessionId]
  /// so deleting students later never erases historical lecture attendance records!
  static Future<List<StudentRecord>> getStudentsForSession(String subjectId, String sessionId) async {
    await _ensureV3Schema(db);
    final rows = await db.rawQuery('''
      SELECT st.*
      FROM students st
      WHERE st.subject_id = ?
        AND (
          st.deleted = 0
          OR EXISTS (
            SELECT 1 FROM attendance a
            WHERE a.session_id = ? AND a.student_id = st.student_id
          )
        )
      ORDER BY st.name COLLATE NOCASE
    ''', [subjectId, sessionId]);
    final list = rows.map(StudentRecord.fromMap).toList();
    final seen = {for (final s in list) s.studentId};
    // Also surface any ad-hoc attendance rows without a student row
    final extra = await db.rawQuery('''
      SELECT a.student_id, MAX(a.marked_at) AS ts
      FROM attendance a
      WHERE a.session_id = ?
      GROUP BY a.student_id
    ''', [sessionId]);
    for (final e in extra) {
      final sid = '${e['student_id'] ?? ''}';
      if (sid.isNotEmpty && !seen.contains(sid)) {
        list.add(StudentRecord(
          subjectId: subjectId,
          studentId: sid,
          name: 'طالب ($sid)',
          updatedAt: (e['ts'] as int?) ?? 0,
        ));
      }
    }
    return list;
  }

  /// Returns `{student_id: section_name}` for students enrolled in [subjectId] who attended
  /// ANY other section's session in the same [weekNumber] (supports simple cross-slot tracking).
  static Future<Map<String, String>> getAlternativeSectionAttendanceInWeek({
    required String subjectId,
    required int weekNumber,
    required String excludeSessionId,
  }) async {
    await _ensureV3Schema(db);
    final rows = await db.rawQuery('''
      SELECT a.student_id, COALESCE(sec.name, '') AS sec_name
      FROM attendance a
      JOIN sessions s ON s.id = a.session_id
      LEFT JOIN sections sec ON sec.id = s.section_id
      WHERE s.subject_id = ?
        AND s.deleted = 0
        AND s.parent_session_id = ''
        AND s.week_number = ?
        AND s.id <> ?
        AND s.section_id <> ''
    ''', [subjectId, weekNumber, excludeSessionId]);
    final out = <String, String>{};
    for (final r in rows) {
      final sid = '${r['student_id'] ?? ''}';
      final sn = '${r['sec_name'] ?? ''}'.trim();
      if (sid.isNotEmpty && sn.isNotEmpty) {
        out[sid] = sn;
      }
    }
    return out;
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

  /// Fast batch import preserving existing `bound_device_tag` and optionally setting `home_section_id`!
  static Future<void> upsertStudentsBulk(
    String subjectId,
    List<Map<String, String>> students, {
    String homeSectionId = '',
  }) async {
    if (students.isEmpty) return;
    await _ensureV3Schema(db);
    final now = _now();
    final secClean = homeSectionId.trim();
    final batch = db.batch();
    for (final s in students) {
      final sid = (s['id'] ?? '').trim();
      final name = (s['name'] ?? '').trim();
      if (sid.length < 4 || name.isEmpty) continue;
      batch.rawInsert(
        secClean.isNotEmpty
            ? '''
              INSERT INTO students (subject_id, student_id, name, bound_device_tag, home_section_id, updated_at, deleted)
              VALUES (?, ?, ?, '', ?, ?, 0)
              ON CONFLICT(subject_id, student_id) DO UPDATE SET
                name = excluded.name,
                home_section_id = excluded.home_section_id,
                updated_at = excluded.updated_at,
                deleted = 0
              '''
            : '''
              INSERT INTO students (subject_id, student_id, name, bound_device_tag, home_section_id, updated_at, deleted)
              VALUES (?, ?, ?, '', '', ?, 0)
              ON CONFLICT(subject_id, student_id) DO UPDATE SET
                name = excluded.name,
                updated_at = excluded.updated_at,
                deleted = 0
              ''',
        secClean.isNotEmpty ? [subjectId, sid, name, secClean, now] : [subjectId, sid, name, now],
      );
    }
    await batch.commit(noResult: true);
  }

  static Future<void> bindDeviceTag(String subjectId, String studentId, String tag) async {
    await db.update(
      'students',
      {'bound_device_tag': tag, 'updated_at': _now()},
      where: 'subject_id = ? AND student_id = ?',
      whereArgs: [subjectId, studentId],
    );
  }

  static Future<void> unbindDeviceTag(String subjectId, String studentId) async {
    await bindDeviceTag(subjectId, studentId, '');
  }

  // ---- Subject Sections / Labs (multiple schedules per subject & cross-section guests!) ----
  static Future<List<SubjectSection>> getSections(String subjectId) async {
    await _ensureV3Schema(db);
    final rows = await db.query(
      'sections',
      where: 'subject_id = ? AND deleted = 0',
      whereArgs: [subjectId],
      orderBy: 'day_of_week ASC, start_time ASC, name COLLATE NOCASE',
    );
    return rows.map(SubjectSection.fromMap).toList();
  }

  static Future<SubjectSection> addSection({
    required String subjectId,
    required String name,
    String kind = 'section',
    int dayOfWeek = 0,
    String startTime = '09:00',
    String endTime = '11:00',
    String room = '',
    String guestPolicy = 'allow_flag',
  }) async {
    await _ensureV3Schema(db);
    final sec = SubjectSection(
      id: newId(),
      subjectId: subjectId,
      name: name.trim(),
      kind: kind,
      dayOfWeek: dayOfWeek,
      startTime: startTime.trim(),
      endTime: endTime.trim(),
      room: room.trim(),
      guestPolicy: guestPolicy,
      updatedAt: _now(),
    );
    await db.insert('sections', {
      'id': sec.id,
      'subject_id': sec.subjectId,
      'name': sec.name,
      'kind': sec.kind,
      'day_of_week': sec.dayOfWeek,
      'start_time': sec.startTime,
      'end_time': sec.endTime,
      'room': sec.room,
      'guest_policy': sec.guestPolicy,
      'updated_at': sec.updatedAt,
      'deleted': 0,
    });
    return sec;
  }

  static Future<void> updateSectionGuestPolicy(String sectionId, String policy) async {
    await _ensureV3Schema(db);
    await db.update(
      'sections',
      {'guest_policy': policy, 'updated_at': _now()},
      where: 'id = ?',
      whereArgs: [sectionId],
    );
  }

  static Future<void> deleteSection(String sectionId) async {
    await _ensureV3Schema(db);
    await db.update(
      'sections',
      {'deleted': 1, 'updated_at': _now()},
      where: 'id = ?',
      whereArgs: [sectionId],
    );
  }

  static Future<void> setStudentSection(String subjectId, String studentId, String sectionId) async {
    await _ensureV3Schema(db);
    await db.update(
      'students',
      {'home_section_id': sectionId, 'updated_at': _now()},
      where: 'subject_id = ? AND student_id = ?',
      whereArgs: [subjectId, studentId],
    );
  }

  /// Searches students across ALL universities & ALL subjects instantly.
  static Future<List<Map<String, Object?>>> searchAllStudents(String query, {int limit = 40}) async {
    final q = query.trim();
    if (q.isEmpty) {
      return db.rawQuery('''
        SELECT st.student_id, st.name,
               COUNT(DISTINCT st.subject_id) AS subjects_count,
               MAX(st.bound_device_tag) AS bound_device_tag
        FROM students st
        JOIN subjects sub ON sub.id = st.subject_id
        WHERE st.deleted = 0 AND sub.deleted = 0
        GROUP BY st.student_id
        ORDER BY st.name COLLATE NOCASE
        LIMIT ?
      ''', [limit]);
    }
    final like = '%$q%';
    return db.rawQuery('''
      SELECT st.student_id, st.name,
             COUNT(DISTINCT st.subject_id) AS subjects_count,
             MAX(st.bound_device_tag) AS bound_device_tag
      FROM students st
      JOIN subjects sub ON sub.id = st.subject_id
      WHERE st.deleted = 0 AND sub.deleted = 0
        AND (st.name LIKE ? OR st.student_id LIKE ?)
      GROUP BY st.student_id
      ORDER BY st.name COLLATE NOCASE
      LIMIT ?
    ''', [like, like, limit]);
  }

  /// Returns complete cross-subject attendance, bonus, and session timeline for one student.
  static Future<List<Map<String, Object?>>> getStudentCrossSubjectStats(String studentId) async {
    return db.rawQuery('''
      SELECT sub.id AS subject_id, sub.name AS subject_name, sub.code AS subject_code,
             sub.university_id, u.name AS university_name,
             st.bound_device_tag,
             (SELECT COUNT(*) FROM sessions s
              WHERE s.subject_id = sub.id AND s.deleted = 0 AND s.parent_session_id = '') AS total_lectures,
             (SELECT COUNT(*) FROM attendance a
              JOIN sessions s ON s.id = a.session_id
              WHERE s.subject_id = sub.id AND s.deleted = 0 AND s.parent_session_id = ''
                AND a.student_id = st.student_id) AS present_count,
             COALESCE((SELECT SUM(points) FROM adjustments ad
              WHERE ad.subject_id = sub.id AND ad.deleted = 0 AND ad.student_id = st.student_id), 0) AS bonus_total
      FROM students st
      JOIN subjects sub ON sub.id = st.subject_id
      JOIN universities u ON u.id = sub.university_id
      WHERE st.student_id = ? AND st.deleted = 0 AND sub.deleted = 0 AND u.deleted = 0
      ORDER BY sub.name COLLATE NOCASE
    ''', [studentId]);
  }

  static Future<List<Map<String, Object?>>> getStudentRecentLectures(String studentId, {int limit = 20}) async {
    return db.rawQuery('''
      SELECT s.id AS session_id, s.code, s.mode, s.started_at,
             sub.id AS subject_id, sub.name AS subject_name, sub.code AS subject_code,
             a.method AS present_method
      FROM students st
      JOIN subjects sub ON sub.id = st.subject_id
      JOIN sessions s ON s.subject_id = sub.id
      LEFT JOIN attendance a ON a.session_id = s.id AND a.student_id = st.student_id
      WHERE st.student_id = ? AND st.deleted = 0 AND sub.deleted = 0
        AND s.deleted = 0 AND s.parent_session_id = ''
      ORDER BY s.started_at DESC
      LIMIT ?
    ''', [studentId, limit]);
  }

  static Future<String> getPreviousLectureNote(String subjectId, String excludeSessionId) async {
    final rows = await db.rawQuery('''
      SELECT note FROM sessions
      WHERE subject_id = ? AND id <> ? AND deleted = 0 AND parent_session_id = '' AND trim(note) <> ''
      ORDER BY started_at DESC
      LIMIT 1
    ''', [subjectId, excludeSessionId]);
    if (rows.isEmpty) return '';
    return ((rows.first['note'] as String?) ?? '').trim();
  }

  // ---- Per-Student Private Professor Notes ----
  static Future<void> _ensureNotesTable() async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS student_notes (
        id TEXT PRIMARY KEY,
        student_id TEXT NOT NULL,
        subject_id TEXT NOT NULL DEFAULT '',
        text TEXT NOT NULL,
        created_at INTEGER NOT NULL
      )
    ''');
  }

  static Future<List<Map<String, Object?>>> getStudentNotes(String studentId) async {
    await _ensureNotesTable();
    return db.query(
      'student_notes',
      where: 'student_id = ?',
      whereArgs: [studentId],
      orderBy: 'created_at DESC',
    );
  }

  static Future<void> addStudentNote(String studentId, String text, {String subjectId = ''}) async {
    await _ensureNotesTable();
    await db.insert('student_notes', {
      'id': newId(),
      'student_id': studentId,
      'subject_id': subjectId,
      'text': text.trim(),
      'created_at': _now(),
    });
  }

  static Future<void> deleteStudentNote(String id) async {
    await _ensureNotesTable();
    await db.delete('student_notes', where: 'id = ?', whereArgs: [id]);
  }

  // ---- Persistent Local AI Chat History (saved offline & preserves file attachments!) ----
  static Future<void> ensureAiChatTable() async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS ai_messages (
        id TEXT PRIMARY KEY,
        from_user INTEGER NOT NULL,
        text TEXT NOT NULL,
        credits_used INTEGER,
        file_path TEXT NOT NULL DEFAULT '',
        file_is_pdf INTEGER NOT NULL DEFAULT 0,
        preview_title TEXT NOT NULL DEFAULT '',
        preview_json TEXT NOT NULL DEFAULT '',
        created_at INTEGER NOT NULL
      )
    ''');
    for (final col in [
      "ALTER TABLE ai_messages ADD COLUMN file_path TEXT NOT NULL DEFAULT ''",
      'ALTER TABLE ai_messages ADD COLUMN file_is_pdf INTEGER NOT NULL DEFAULT 0',
      "ALTER TABLE ai_messages ADD COLUMN preview_title TEXT NOT NULL DEFAULT ''",
      "ALTER TABLE ai_messages ADD COLUMN preview_json TEXT NOT NULL DEFAULT ''",
    ]) {
      try {
        await db.execute(col);
      } catch (_) {}
    }
  }

  static Future<List<Map<String, Object?>>> getAiMessages({int limit = 120}) async {
    await ensureAiChatTable();
    return db.query('ai_messages', orderBy: 'created_at ASC', limit: limit);
  }

  static Future<void> addAiMessage({
    required bool fromUser,
    required String text,
    int? creditsUsed,
    String filePath = '',
    bool fileIsPdf = false,
    String previewTitle = '',
    String previewJson = '',
  }) async {
    await ensureAiChatTable();
    await db.insert('ai_messages', {
      'id': newId(),
      'from_user': fromUser ? 1 : 0,
      'text': text,
      'credits_used': creditsUsed,
      'file_path': filePath,
      'file_is_pdf': fileIsPdf ? 1 : 0,
      'preview_title': previewTitle,
      'preview_json': previewJson,
      'created_at': _now(),
    });
  }

  static Future<void> clearAiMessages() async {
    await ensureAiChatTable();
    await db.delete('ai_messages');
  }

  static Future<void> deleteStudent(String subjectId, String studentId) async {
    await db.update(
      'students',
      {'deleted': 1, 'updated_at': _now()},
      where: 'subject_id = ? AND student_id = ?',
      whereArgs: [subjectId, studentId],
    );
  }

  /// Soft-deletes ALL students in a subject locally (handy after clearing a bad import).
  static Future<int> deleteAllStudents(String subjectId) async {
    return db.update(
      'students',
      {'deleted': 1, 'updated_at': _now()},
      where: 'subject_id = ? AND deleted = 0',
      whereArgs: [subjectId],
    );
  }

  // ---- Lecture Sessions & Confirmation Rounds ----
  static Future<List<LectureSession>> getSessions(String subjectId) async {
    final rows = await db.query(
      'sessions',
      where: "subject_id = ? AND deleted = 0 AND parent_session_id = ''",
      whereArgs: [subjectId],
      orderBy: 'started_at DESC',
    );
    return rows.map(LectureSession.fromMap).toList();
  }

  static Future<List<Map<String, Object?>>> getRecentSessions({int limit = 5}) async {
    return db.rawQuery('''
      SELECT s.id, s.subject_id, s.code, s.title, s.secret, s.started_at, s.note,
             s.mode, s.max_hops, s.window_hours, s.parent_session_id,
             s.round_number, s.confirm_policy, s.updated_at, s.deleted,
             sub.name AS subject_name, sub.code AS subject_code, sub.university_id,
             (SELECT COUNT(*) FROM attendance a WHERE a.session_id = s.id) AS present_count,
             (SELECT COUNT(*) FROM students st WHERE st.subject_id = s.subject_id AND st.deleted = 0) AS total_students,
             COALESCE((SELECT o.synced FROM offline_sessions o WHERE o.local_session_id = s.id), 1) AS is_synced
      FROM sessions s
      JOIN subjects sub ON sub.id = s.subject_id
      WHERE s.deleted = 0 AND sub.deleted = 0 AND s.parent_session_id = ''
      ORDER BY s.started_at DESC
      LIMIT ?
    ''', [limit]);
  }

  static Future<List<LectureSession>> getConfirmationRounds(String parentSessionId) async {
    final rows = await db.query(
      'sessions',
      where: 'parent_session_id = ? AND deleted = 0',
      whereArgs: [parentSessionId],
      orderBy: 'round_number ASC',
    );
    return rows.map(LectureSession.fromMap).toList();
  }

  static Future<LectureSession> createSession({
    required String subjectId,
    required String code,
    String title = '',
    required String secret,
    String mode = 'br',
    int maxHops = 2,
    int windowHours = 12,
    String parentSessionId = '',
    int roundNumber = 1,
    String sectionId = '',
    int weekNumber = 1,
  }) async {
    await _ensureV3Schema(db);
    final now = _now();
    final s = LectureSession(
      id: newId(),
      subjectId: subjectId,
      code: code,
      title: title.trim(),
      secret: secret,
      startedAt: now,
      mode: mode,
      maxHops: maxHops,
      windowHours: windowHours,
      parentSessionId: parentSessionId,
      roundNumber: roundNumber,
      sectionId: sectionId,
      weekNumber: weekNumber,
      updatedAt: now,
    );
    await db.insert('sessions', {
      'id': s.id,
      'subject_id': s.subjectId,
      'code': s.code,
      'title': s.title,
      'secret': s.secret,
      'started_at': s.startedAt,
      'note': '',
      'mode': s.mode,
      'max_hops': s.maxHops,
      'window_hours': s.windowHours,
      'parent_session_id': s.parentSessionId,
      'round_number': s.roundNumber,
      'confirm_policy': '',
      'section_id': s.sectionId,
      'week_number': s.weekNumber,
      'updated_at': s.updatedAt,
      'deleted': 0,
    });
    return s;
  }

  static Future<void> updateSessionTitle(String sessionId, String title) async {
    await _ensureV3Schema(db);
    await db.update(
      'sessions',
      {'title': title.trim(), 'updated_at': _now()},
      where: 'id = ?',
      whereArgs: [sessionId],
    );
  }

  static Future<void> setConfirmPolicy(String sessionId, String policy) async {
    await db.update(
      'sessions',
      {'confirm_policy': policy, 'updated_at': _now()},
      where: 'id = ?',
      whereArgs: [sessionId],
    );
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
    final now = _now();
    await db.update('sessions', {'deleted': 1, 'updated_at': now}, where: 'id = ?', whereArgs: [sessionId]);
    await db.update('sessions', {'deleted': 1, 'updated_at': now}, where: 'parent_session_id = ?', whereArgs: [sessionId]);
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
    String guestFromSectionId = '',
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
        'guest_from_section_id': guestFromSectionId,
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
      WHERE s.subject_id = ? AND s.deleted = 0 AND s.parent_session_id = ''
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

  static Future<void> addBulkAdjustment({
    required String subjectId,
    required List<String> studentIds,
    required int points,
    String reason = '',
  }) async {
    final now = _now();
    final batch = db.batch();
    for (final sid in studentIds) {
      batch.insert('adjustments', {
        'id': newId(),
        'subject_id': subjectId,
        'student_id': sid,
        'points': points,
        'reason': reason.trim(),
        'created_at': now,
        'updated_at': now,
        'deleted': 0,
      });
    }
    await batch.commit(noResult: true);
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

  static Future<void> updateStudentCourse(String id, String name, String hall, int day, int minutes) async {
    await db.update(
      'student_courses',
      {
        'name': name.trim(),
        'hall': hall.trim(),
        'day': day,
        'minutes': minutes,
      },
      where: 'id = ?',
      whereArgs: [id],
    );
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

  // ---- Instant Realistic Demo Seeder (1-tap so Doctor app feels ALIVE immediately!) ----
  static Future<University> seedDemoData() async {
    final uni = await addUniversity('جامعة المنوفية');
    final os = await addSubject(uni.id, 'Operating Systems', 'M55');
    await addSubject(uni.id, 'Computer Networks', 'CS312');

    final demoStudents = [
      ('202500101', 'يوسف عماد'),
      ('202500102', 'مريم طارق'),
      ('202500103', 'عمر حسام'),
      ('202500104', 'آية مجدي'),
      ('202500105', 'كريم أشرف'),
      ('202500106', 'سارة هاني'),
      ('202500107', 'نور الهدى محمد'),
      ('202500108', 'زياد محمود'),
      ('202500109', 'منة الله ياسر'),
      ('202500110', 'سلمى عادل'),
      ('202500111', 'مصطفى سامح'),
      ('202500112', 'حبيبة وليد'),
    ];
    for (final s in demoStudents) {
      await upsertStudent(os.id, s.$1, s.$2);
    }

    final lec1 = await createSession(
      subjectId: os.id,
      code: SignalV2.generateBrCode(maxHops: 2),
      secret: SajjilSecurity.generateSessionSecret(),
      mode: 'br',
      maxHops: 2,
      windowHours: 12,
    );
    await updateSessionNote(lec1.id, 'راجع شابتر 4 (CPU Scheduling) قبل المحاضرة الجاية');
    for (int i = 0; i < 8; i++) {
      await markPresent(sessionId: lec1.id, studentId: demoStudents[i].$1, method: i < 5 ? 'br' : 'qr');
    }

    final lec2 = await createSession(
      subjectId: os.id,
      code: SignalV2.generateAtCode(),
      secret: SajjilSecurity.generateSessionSecret(),
      mode: 'at',
      maxHops: 0,
      windowHours: 24,
    );
    for (int i = 0; i < 10; i++) {
      await markPresent(sessionId: lec2.id, studentId: demoStudents[i].$1, method: 'at');
    }
    return uni;
  }
}

// ---------------------------------------------------------------------
// Offline Proof Queue & Deleted-Attendance Blacklist Helpers (Signal v2)
// ---------------------------------------------------------------------
extension LocalDbSignalV2 on LocalDb {
  static Future<void> ensureV2Tables() async {
    final d = LocalDb.db;
    await d.execute('''
      CREATE TABLE IF NOT EXISTS proof_queue (
        id TEXT PRIMARY KEY,
        lecture_code TEXT NOT NULL,
        student_id TEXT NOT NULL,
        device_tag TEXT NOT NULL DEFAULT '',
        hop INTEGER NOT NULL DEFAULT 0,
        slot INTEGER NOT NULL,
        token TEXT NOT NULL,
        window_hours INTEGER NOT NULL DEFAULT 48,
        status TEXT NOT NULL DEFAULT 'pending',
        reject_reason TEXT NOT NULL DEFAULT '',
        captured_at INTEGER NOT NULL,
        UNIQUE(lecture_code, slot)
      )
    ''');
    try {
      final cols = await d.rawQuery('PRAGMA table_info(proof_queue)');
      final names = cols.map((c) => c['name'] as String).toSet();
      if (!names.contains('reject_reason')) {
        await d.execute("ALTER TABLE proof_queue ADD COLUMN reject_reason TEXT NOT NULL DEFAULT ''");
      }
    } catch (_) {}
    await d.execute('''
      CREATE TABLE IF NOT EXISTS removed_attendance (
        session_id TEXT NOT NULL,
        student_id TEXT NOT NULL,
        removed_at INTEGER NOT NULL,
        PRIMARY KEY (session_id, student_id)
      )
    ''');
    await d.execute('''
      CREATE TABLE IF NOT EXISTS saved_reports (
        id TEXT PRIMARY KEY,
        title TEXT NOT NULL,
        kind TEXT NOT NULL,
        file_path TEXT NOT NULL,
        row_count INTEGER NOT NULL DEFAULT 0,
        preview_json TEXT NOT NULL DEFAULT '',
        created_at INTEGER NOT NULL
      )
    ''');
  }

  static Future<void> saveLocalReport({
    required String title,
    required String kind,
    required String filePath,
    required int rowCount,
    String previewJson = '',
  }) async {
    await ensureV2Tables();
    await LocalDb.db.insert(
      'saved_reports',
      {
        'id': LocalDb.newId(),
        'title': title.trim(),
        'kind': kind,
        'file_path': filePath,
        'row_count': rowCount,
        'preview_json': previewJson,
        'created_at': DateTime.now().millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  static Future<List<Map<String, Object?>>> getSavedReports({int limit = 40}) async {
    await ensureV2Tables();
    return LocalDb.db.query('saved_reports', orderBy: 'created_at DESC', limit: limit);
  }

  static Future<void> deleteSavedReport(String id) async {
    await ensureV2Tables();
    await LocalDb.db.delete('saved_reports', where: 'id = ?', whereArgs: [id]);
  }

  static Future<void> enqueueProof({
    required String lectureCode,
    required String studentId,
    required String deviceTag,
    required int hop,
    required int slot,
    required String token,
    int windowHours = 48,
  }) async {
    await ensureV2Tables();
    await LocalDb.db.insert(
      'proof_queue',
      {
        'id': LocalDb.newId(),
        'lecture_code': lectureCode,
        'student_id': studentId,
        'device_tag': deviceTag,
        'hop': hop,
        'slot': slot,
        'token': token,
        'window_hours': windowHours,
        'status': 'pending',
        'captured_at': DateTime.now().millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
  }

  static Future<List<Map<String, Object?>>> getProofQueue() async {
    await ensureV2Tables();
    return LocalDb.db.query('proof_queue', orderBy: 'captured_at DESC');
  }

  static Future<void> blacklistStudent(String sessionId, String studentId) async {
    await ensureV2Tables();
    await LocalDb.db.insert(
      'removed_attendance',
      {
        'session_id': sessionId,
        'student_id': studentId,
        'removed_at': DateTime.now().millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  static Future<bool> isBlacklisted(String sessionId, String studentId) async {
    await ensureV2Tables();
    final rows = await LocalDb.db.query(
      'removed_attendance',
      where: 'session_id = ? AND student_id = ?',
      whereArgs: [sessionId, studentId],
      limit: 1,
    );
    return rows.isNotEmpty;
  }
}
