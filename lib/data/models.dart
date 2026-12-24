class University {
  final String id;
  final String name;
  final int updatedAt;

  const University({
    required this.id,
    required this.name,
    required this.updatedAt,
  });

  factory University.fromMap(Map<String, Object?> m) => University(
        id: m['id'] as String,
        name: m['name'] as String,
        updatedAt: m['updated_at'] as int? ?? 0,
      );
}

class Subject {
  final String id;
  final String universityId;
  final String name;
  final String code;
  final int updatedAt;

  const Subject({
    required this.id,
    required this.universityId,
    required this.name,
    required this.code,
    required this.updatedAt,
  });

  factory Subject.fromMap(Map<String, Object?> m) => Subject(
        id: m['id'] as String,
        universityId: m['university_id'] as String,
        name: m['name'] as String,
        code: m['code'] as String,
        updatedAt: m['updated_at'] as int? ?? 0,
      );
}

class StudentRecord {
  final String subjectId;
  final String studentId;
  final String name;
  final String boundDeviceTag;
  final int updatedAt;

  const StudentRecord({
    required this.subjectId,
    required this.studentId,
    required this.name,
    this.boundDeviceTag = '',
    required this.updatedAt,
  });

  factory StudentRecord.fromMap(Map<String, Object?> m) => StudentRecord(
        subjectId: m['subject_id'] as String,
        studentId: m['student_id'] as String,
        name: m['name'] as String,
        boundDeviceTag: (m['bound_device_tag'] as String?) ?? '',
        updatedAt: m['updated_at'] as int? ?? 0,
      );
}

class LectureSession {
  final String id;
  final String subjectId;
  final String code;
  final String secret;
  final int startedAt;
  final String note;
  final String mode; // 'at' | 'br'
  final int maxHops; // 0..5 or -1 (unlimited)
  final int windowHours; // 12, 24, 48, 72, 168, 336
  final String parentSessionId; // '' for main lecture, or parent ID for confirmation round
  final int roundNumber; // 1 for main, 2+ for extra confirmation rounds
  final String confirmPolicy; // '' | 'all' | 'any'
  final int updatedAt;

  const LectureSession({
    required this.id,
    required this.subjectId,
    required this.code,
    required this.secret,
    required this.startedAt,
    this.note = '',
    this.mode = 'br',
    this.maxHops = 2,
    this.windowHours = 12,
    this.parentSessionId = '',
    this.roundNumber = 1,
    this.confirmPolicy = '',
    required this.updatedAt,
  });

  factory LectureSession.fromMap(Map<String, Object?> m) => LectureSession(
        id: m['id'] as String,
        subjectId: m['subject_id'] as String,
        code: m['code'] as String,
        secret: m['secret'] as String,
        startedAt: m['started_at'] as int,
        note: (m['note'] as String?) ?? '',
        mode: (m['mode'] as String?) ?? 'br',
        maxHops: m['max_hops'] as int? ?? 2,
        windowHours: m['window_hours'] as int? ?? 12,
        parentSessionId: (m['parent_session_id'] as String?) ?? '',
        roundNumber: m['round_number'] as int? ?? 1,
        confirmPolicy: (m['confirm_policy'] as String?) ?? '',
        updatedAt: m['updated_at'] as int? ?? 0,
      );
}

class AttendanceEntry {
  final String sessionId;
  final String studentId;
  final int markedAt;
  final String method; // 'ble' | 'br' | 'qr' | 'manual'
  final String deviceTag;

  const AttendanceEntry({
    required this.sessionId,
    required this.studentId,
    required this.markedAt,
    required this.method,
    this.deviceTag = '',
  });

  factory AttendanceEntry.fromMap(Map<String, Object?> m) => AttendanceEntry(
        sessionId: m['session_id'] as String,
        studentId: m['student_id'] as String,
        markedAt: m['marked_at'] as int,
        method: (m['method'] as String?) ?? 'manual',
        deviceTag: (m['device_tag'] as String?) ?? '',
      );
}

class AdjustmentEntry {
  final String id;
  final String subjectId;
  final String studentId;
  final int points;
  final String reason;
  final int createdAt;

  const AdjustmentEntry({
    required this.id,
    required this.subjectId,
    required this.studentId,
    required this.points,
    this.reason = '',
    required this.createdAt,
  });

  factory AdjustmentEntry.fromMap(Map<String, Object?> m) => AdjustmentEntry(
        id: m['id'] as String,
        subjectId: m['subject_id'] as String,
        studentId: m['student_id'] as String,
        points: m['points'] as int? ?? 0,
        reason: (m['reason'] as String?) ?? '',
        createdAt: m['created_at'] as int? ?? 0,
      );
}

class StudentCourse {
  final String id;
  final String name;
  final String hall;
  final int day; // 0=Sat .. 6=Fri, -1=none
  final int minutes; // minutes since midnight, -1=none

  const StudentCourse({
    required this.id,
    required this.name,
    this.hall = '',
    this.day = -1,
    this.minutes = -1,
  });

  factory StudentCourse.fromMap(Map<String, Object?> m) => StudentCourse(
        id: m['id'] as String,
        name: m['name'] as String,
        hall: (m['hall'] as String?) ?? '',
        day: m['day'] as int? ?? -1,
        minutes: m['minutes'] as int? ?? -1,
      );
}

class StudentHistoryItem {
  final String id;
  final String subjectName;
  final String lectureCode;
  final String method; // 'at' | 'br' | 'ble' | 'qr'
  final int checkedAt;

  const StudentHistoryItem({
    required this.id,
    required this.subjectName,
    required this.lectureCode,
    required this.method,
    required this.checkedAt,
  });

  factory StudentHistoryItem.fromMap(Map<String, Object?> m) => StudentHistoryItem(
        id: m['id'] as String,
        subjectName: m['subject_name'] as String,
        lectureCode: m['lecture_code'] as String,
        method: m['method'] as String,
        checkedAt: m['checked_at'] as int,
      );
}

class StudentExcuse {
  final String id;
  final String subjectName;
  final String details;
  final String status; // 'pending' | 'approved' | 'rejected'
  final int createdAt;

  const StudentExcuse({
    required this.id,
    required this.subjectName,
    required this.details,
    this.status = 'pending',
    required this.createdAt,
  });

  factory StudentExcuse.fromMap(Map<String, Object?> m) => StudentExcuse(
        id: m['id'] as String,
        subjectName: m['subject_name'] as String,
        details: m['details'] as String,
        status: (m['status'] as String?) ?? 'pending',
        createdAt: m['created_at'] as int? ?? 0,
      );
}
