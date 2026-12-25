import 'dart:convert';

import '../data/local_db.dart';
import 'supabase_service.dart';

class CatalogFaculty {
  final String id;
  final String nameAr;
  final String nameEn;

  const CatalogFaculty({
    required this.id,
    required this.nameAr,
    required this.nameEn,
  });

  String label(bool ar) => ar ? nameAr : (nameEn.isNotEmpty ? nameEn : nameAr);
}

class CatalogUniversity {
  final String id;
  final String nameAr;
  final String nameEn;
  final List<CatalogFaculty> faculties;

  const CatalogUniversity({
    required this.id,
    required this.nameAr,
    required this.nameEn,
    required this.faculties,
  });

  String label(bool ar) => ar ? nameAr : (nameEn.isNotEmpty ? nameEn : nameAr);
}

/// Offline-first Egyptian Universities & Faculties catalog:
///   - Fetches once from Supabase `list_universities_catalog()` (single tiny payload < 8 KB!)
///   - Caches locally in SQLite `kv` so it never wastes Egypt limited mobile data
///   - Ships with an offline fallback list for day-one zero-internet reliability
class CatalogService {
  static const _kvKey = 'cached_univ_catalog_v1';
  static const _kvTimeKey = 'cached_univ_catalog_at_v1';
  static const _ttlMs = 7 * 24 * 3600 * 1000; // 7 days (saves Egypt limited mobile data!)

  static const List<CatalogFaculty> _defaultFaculties = [
    CatalogFaculty(id: 'f1', nameAr: 'الحاسبات والمعلومات', nameEn: 'Computers & Information'),
    CatalogFaculty(id: 'f2', nameAr: 'الذكاء الاصطناعي', nameEn: 'Artificial Intelligence'),
    CatalogFaculty(id: 'f3', nameAr: 'الهندسة', nameEn: 'Engineering'),
    CatalogFaculty(id: 'f4', nameAr: 'العلوم', nameEn: 'Science'),
    CatalogFaculty(id: 'f5', nameAr: 'الطب البشري', nameEn: 'Medicine'),
    CatalogFaculty(id: 'f6', nameAr: 'الصيدلة', nameEn: 'Pharmacy'),
    CatalogFaculty(id: 'f7', nameAr: 'التجارة', nameEn: 'Commerce'),
    CatalogFaculty(id: 'f8', nameAr: 'الحقوق', nameEn: 'Law'),
    CatalogFaculty(id: 'f9', nameAr: 'التربية', nameEn: 'Education'),
    CatalogFaculty(id: 'f10', nameAr: 'الآداب', nameEn: 'Arts'),
  ];

  static const List<CatalogUniversity> _fallback = [
    CatalogUniversity(id: 'u1', nameAr: 'جامعة المنوفية', nameEn: 'Menoufia University', faculties: _defaultFaculties),
    CatalogUniversity(id: 'u2', nameAr: 'جامعة القاهرة', nameEn: 'Cairo University', faculties: _defaultFaculties),
    CatalogUniversity(id: 'u3', nameAr: 'جامعة عين شمس', nameEn: 'Ain Shams University', faculties: _defaultFaculties),
    CatalogUniversity(id: 'u4', nameAr: 'جامعة الإسكندرية', nameEn: 'Alexandria University', faculties: _defaultFaculties),
    CatalogUniversity(id: 'u5', nameAr: 'جامعة المنصورة', nameEn: 'Mansoura University', faculties: _defaultFaculties),
    CatalogUniversity(id: 'u6', nameAr: 'جامعة طنطا', nameEn: 'Tanta University', faculties: _defaultFaculties),
    CatalogUniversity(id: 'u7', nameAr: 'جامعة الزقازيق', nameEn: 'Zagazig University', faculties: _defaultFaculties),
    CatalogUniversity(id: 'u8', nameAr: 'جامعة أسيوط', nameEn: 'Assiut University', faculties: _defaultFaculties),
    CatalogUniversity(id: 'u9', nameAr: 'جامعة حلوان', nameEn: 'Helwan University', faculties: _defaultFaculties),
    CatalogUniversity(id: 'u10', nameAr: 'جامعة بنها', nameEn: 'Benha University', faculties: _defaultFaculties),
    CatalogUniversity(id: 'u11', nameAr: 'جامعة الأزهر', nameEn: 'Al-Azhar University', faculties: _defaultFaculties),
  ];

  static List<CatalogUniversity> _parse(dynamic raw) {
    if (raw is! List) return [];
    final out = <CatalogUniversity>[];
    for (final item in raw) {
      if (item is! Map) continue;
      final nameAr = '${item['name_ar'] ?? ''}'.trim();
      if (nameAr.isEmpty) continue;
      final facsRaw = item['faculties'];
      final facs = <CatalogFaculty>[];
      if (facsRaw is List) {
        for (final f in facsRaw) {
          if (f is! Map) continue;
          final fn = '${f['name_ar'] ?? ''}'.trim();
          if (fn.isEmpty) continue;
          facs.add(CatalogFaculty(id: '${f['id'] ?? fn}', nameAr: fn, nameEn: '${f['name_en'] ?? ''}'.trim()));
        }
      }
      out.add(CatalogUniversity(
        id: '${item['id'] ?? nameAr}',
        nameAr: nameAr,
        nameEn: '${item['name_en'] ?? ''}'.trim(),
        faculties: facs.isEmpty ? _defaultFaculties : facs,
      ));
    }
    return out;
  }

  /// Returns cached catalog instantly, refreshing from Supabase at most once every 7 days.
  static Future<List<CatalogUniversity>> load({bool refresh = true, bool forceRefresh = false}) async {
    List<CatalogUniversity> cached = [];
    int cachedAt = 0;
    try {
      final raw = await LocalDb.getKv(_kvKey);
      if (raw != null && raw.isNotEmpty) {
        cached = _parse(jsonDecode(raw));
      }
      cachedAt = int.tryParse((await LocalDb.getKv(_kvTimeKey)) ?? '0') ?? 0;
    } catch (_) {}

    final fresh = cached.isNotEmpty && (DateTime.now().millisecondsSinceEpoch - cachedAt) < _ttlMs;
    if (refresh && (forceRefresh || !fresh) && SupabaseService.isReady) {
      final remote = await SupabaseService.fetchUniversitiesCatalog();
      if (remote.isNotEmpty) {
        await LocalDb.setKv(_kvKey, jsonEncode(remote));
        await LocalDb.setKv(_kvTimeKey, '${DateTime.now().millisecondsSinceEpoch}');
        return _parse(remote);
      }
    }
    return cached.isNotEmpty ? cached : _fallback;
  }
}
