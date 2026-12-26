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

class SubjectSection {
  final String id;
  final String subjectId;
  final String name; // e.g. 'سكشن 1', 'معمل A'
  final String kind; // 'section' | 'lab' | 'lecture'
  final int dayOfWeek; // 0=Sat .. 6=Fri
  final String startTime; // e.g. '09:00'
  final String endTime; // e.g. '11:00'
  final String room;
  final String guestPolicy; // 'allow_flag' | 'pending' | 'deny'
  final int updatedAt;

  const SubjectSection({
    required this.id,
    required this.subjectId,
    required this.name,
    this.kind = 'section',
    this.dayOfWeek = 0,
    this.startTime = '09:00',
    this.endTime = '11:00',
    this.room = '',
    this.guestPolicy = 'allow_flag',
    required this.updatedAt,
  });

  factory SubjectSection.fromMap(Map<String, Object?> m) => SubjectSection(
        id: m['id'] as String,
        subjectId: m['subject_id'] as String,
        name: m['name'] as String,
        kind: (m['kind'] as String?) ?? 'section',
        dayOfWeek: m['day_of_week'] as int? ?? 0,
        startTime: (m['start_time'] as String?) ?? '09:00',
        endTime: (m['end_time'] as String?) ?? '11:00',
        room: (m['room'] as String?) ?? '',
        guestPolicy: (m['guest_policy'] as String?) ?? 'allow_flag',
        updatedAt: m['updated_at'] as int? ?? 0,
      );
}

class StudentRecord {
  final String subjectId;
  final String studentId;
  final String name;
  final String boundDeviceTag;
  final String homeSectionId; // '' if unassigned / lecture-only
  final int updatedAt;

  const StudentRecord({
    required this.subjectId,
    required this.studentId,
    required this.name,
    this.boundDeviceTag = '',
    this.homeSectionId = '',
    required this.updatedAt,
  });

  factory StudentRecord.fromMap(Map<String, Object?> m) => StudentRecord(
        subjectId: m['subject_id'] as String,
        studentId: m['student_id'] as String,
        name: m['name'] as String,
        boundDeviceTag: (m['bound_device_tag'] as String?) ?? '',
        homeSectionId: (m['home_section_id'] as String?) ?? '',
        updatedAt: m['updated_at'] as int? ?? 0,
      );
}

class LectureSession {
  final String id;
  final String subjectId;
  final String code;
  final String title;
  final String secret;
  final int startedAt;
  final String note;
  final String mode; // 'at' | 'br'
  final int maxHops; // 0..5 or -1 (unlimited)
  final int windowHours; // 12, 24, 48, 72, 168, 336
  final String parentSessionId; // '' for main lecture, or parent ID for confirmation round
  final int roundNumber; // 1 for main, 2+ for extra confirmation rounds
  final String confirmPolicy; // '' | 'all' | 'any'
  final String sectionId; // '' for general lecture, or SubjectSection.id
  final int weekNumber; // 1..20 for cross-section weekly tracking
  final int updatedAt;

  const LectureSession({
    required this.id,
    required this.subjectId,
    required this.code,
    this.title = '',
    required this.secret,
    required this.startedAt,
    this.note = '',
    this.mode = 'br',
    this.maxHops = 2,
    this.windowHours = 12,
    this.parentSessionId = '',
    this.roundNumber = 1,
    this.confirmPolicy = '',
    this.sectionId = '',
    this.weekNumber = 1,
    required this.updatedAt,
  });

  factory LectureSession.fromMap(Map<String, Object?> m) => LectureSession(
        id: m['id'] as String,
        subjectId: m['subject_id'] as String,
        code: m['code'] as String,
        title: (m['title'] as String?) ?? '',
        secret: m['secret'] as String,
        startedAt: m['started_at'] as int,
        note: (m['note'] as String?) ?? '',
        mode: (m['mode'] as String?) ?? 'br',
        maxHops: m['max_hops'] as int? ?? 2,
        windowHours: m['window_hours'] as int? ?? 12,
        parentSessionId: (m['parent_session_id'] as String?) ?? '',
        roundNumber: m['round_number'] as int? ?? 1,
        confirmPolicy: (m['confirm_policy'] as String?) ?? '',
        sectionId: (m['section_id'] as String?) ?? '',
        weekNumber: m['week_number'] as int? ?? 1,
        updatedAt: m['updated_at'] as int? ?? 0,
      );
}

class AttendanceEntry {
  final String sessionId;
  final String studentId;
  final int markedAt;
  final String method; // 'ble' | 'br' | 'qr' | 'manual'
  final String deviceTag;
  final String guestFromSectionId; // non-empty when attending outside home section!

  const AttendanceEntry({
    required this.sessionId,
    required this.studentId,
    required this.markedAt,
    required this.method,
    this.deviceTag = '',
    this.guestFromSectionId = '',
  });

  factory AttendanceEntry.fromMap(Map<String, Object?> m) => AttendanceEntry(
        sessionId: m['session_id'] as String,
        studentId: m['student_id'] as String,
        markedAt: m['marked_at'] as int,
        method: (m['method'] as String?) ?? 'manual',
        deviceTag: (m['device_tag'] as String?) ?? '',
        guestFromSectionId: (m['guest_from_section_id'] as String?) ?? '',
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
