import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/i18n.dart';
import '../../core/theme.dart';
import '../../services/supabase_service.dart';

/// Partner Courses & Training Directory (non-intrusive indirect sponsorship!):
///   Students search for Cyber Security, AI, Programming, English, etc.
///   Managed dynamically from Sajjil OS (`admin/index.html`) — zero app updates needed!
class CoursesCatalogPage extends StatefulWidget {
  const CoursesCatalogPage({super.key});

  @override
  State<CoursesCatalogPage> createState() => _CoursesCatalogPageState();
}

class _CoursesCatalogPageState extends State<CoursesCatalogPage> {
  final _searchC = TextEditingController();
  String _category = '';
  List<Map<String, dynamic>> _courses = [];
  bool _loading = true;

  static const _cats = [
    ('', 'الكل', 'All'),
    ('cyber', 'سايبر سيكيورتي', 'Cyber Security'),
    ('programming', 'برمجة', 'Programming'),
    ('ai', 'ذكاء اصطناعي', 'AI & Data'),
    ('design', 'تصميم', 'Design'),
    ('english', 'لغات', 'Languages'),
    ('business', 'إدارة وتطوير', 'Business'),
  ];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _searchC.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final rows = await SupabaseService.fetchPartnerCourses(
      query: _searchC.text.trim(),
      category: _category,
    );
    if (mounted) {
      setState(() {
        _courses = rows;
        _loading = false;
      });
    }
  }

  Future<void> _openCourse(Map<String, dynamic> c) async {
    final id = '${c['id'] ?? ''}';
    final rawUrl = '${c['url'] ?? ''}'.trim();
    if (id.isNotEmpty) {
      SupabaseService.trackCourseClick(id);
    }
    if (rawUrl.isEmpty) return;
    final uri = Uri.tryParse(rawUrl.startsWith('http') ? rawUrl : 'https://$rawUrl');
    if (uri != null) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ar = appLang.value == 'ar';
    return Scaffold(
      appBar: AppBar(
        title: Text(ar ? 'دليل الكورسات والتدريب' : 'Courses & Training'),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
            child: TextField(
              controller: _searchC,
              textInputAction: TextInputAction.search,
              onSubmitted: (_) => _load(),
              onChanged: (v) {
                setState(() {});
                if (v.isEmpty) _load();
              },
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: _searchC.text.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear_rounded),
                        onPressed: () {
                          _searchC.clear();
                          _load();
                        },
                      )
                    : IconButton(
                        icon: const Icon(Icons.arrow_forward_rounded),
                        onPressed: _load,
                      ),
                hintText: ar ? 'دوّر على كورس: سايبر سيكيورتي، برمجة، AI...' : 'Search: Cyber Security, Flutter, AI...',
              ),
            ),
          ),
          SizedBox(
            height: 44,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              children: _cats.map((cat) {
                final sel = _category == cat.$1;
                return Padding(
                  padding: const EdgeInsetsDirectional.only(end: 8),
                  child: ChoiceChip(
                    label: Text(ar ? cat.$2 : cat.$3, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                    selected: sel,
                    selectedColor: SajjilTheme.emeraldDark,
                    labelStyle: TextStyle(color: sel ? Colors.white : null),
                    onSelected: (_) {
                      setState(() => _category = cat.$1);
                      _load();
                    },
                  ),
                );
              }).toList(),
            ),
          ),
          const SizedBox(height: 6),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : RefreshIndicator(
                    onRefresh: _load,
                    child: _courses.isEmpty
                        ? ListView(
                            padding: const EdgeInsets.all(24),
                            children: [
                              const SizedBox(height: 50),
                              const Icon(Icons.school_outlined, size: 54, color: Colors.grey),
                              const SizedBox(height: 12),
                              Text(
                                ar
                                    ? 'لسه مفيش كورسات مضافة في القسم ده حاليًا.\nهنا هتظهرلك كورسات وتدريبات معتمدة بخصومات خاصة لطلاب سجّل!'
                                    : 'No partner courses listed here yet.',
                                textAlign: TextAlign.center,
                              ),
                            ],
                          )
                        : ListView.separated(
                            padding: const EdgeInsets.all(16),
                            itemCount: _courses.length,
                            separatorBuilder: (_, __) => const SizedBox(height: 10),
                            itemBuilder: (_, i) {
                              final c = _courses[i];
                              final featured = c['is_featured'] == true;
                              final provider = '${c['provider'] ?? ''}'.trim();
                              final price = '${c['price_text'] ?? ''}'.trim();
                              final mode = '${c['delivery_mode'] ?? 'online'}';
                              final city = '${c['city'] ?? ''}'.trim();
                              final url = '${c['url'] ?? ''}'.trim();
                              final modeTxt = mode == 'offline'
                                  ? (ar ? 'حضوري${city.isNotEmpty ? " • $city" : ""}' : 'In-person')
                                  : (mode == 'hybrid' ? (ar ? 'هجين' : 'Hybrid') : (ar ? 'أونلاين' : 'Online'));
                              return Card(
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(18),
                                  side: featured
                                      ? const BorderSide(color: SajjilTheme.amber, width: 1.4)
                                      : BorderSide.none,
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.all(15),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Expanded(
                                            child: Text(
                                              '${c['title'] ?? ''}',
                                              style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w900),
                                            ),
                                          ),
                                          if (featured)
                                            Container(
                                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                              decoration: BoxDecoration(
                                                color: SajjilTheme.amber.withValues(alpha: 0.2),
                                                borderRadius: BorderRadius.circular(99),
                                              ),
                                              child: Text(
                                                ar ? 'مميّز ⭐' : 'Featured',
                                                style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w900, color: SajjilTheme.amber),
                                              ),
                                            ),
                                        ],
                                      ),
                                      if (provider.isNotEmpty) ...[
                                        const SizedBox(height: 3),
                                        Text(
                                          provider,
                                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: SajjilTheme.cobaltSky),
                                        ),
                                      ],
                                      if ('${c['description'] ?? ''}'.trim().isNotEmpty) ...[
                                        const SizedBox(height: 6),
                                        Text(
                                          '${c['description']}',
                                          style: TextStyle(fontSize: 12.5, height: 1.4, color: Theme.of(context).colorScheme.onSurfaceVariant),
                                        ),
                                      ],
                                      const SizedBox(height: 10),
                                      Wrap(
                                        spacing: 8,
                                        runSpacing: 6,
                                        children: [
                                          _Tag(label: modeTxt, color: SajjilTheme.emerald),
                                          if (price.isNotEmpty) _Tag(label: price, color: SajjilTheme.violet),
                                        ],
                                      ),
                                      if (url.isNotEmpty) ...[
                                        const SizedBox(height: 12),
                                        SizedBox(
                                          width: double.infinity,
                                          child: FilledButton.icon(
                                            style: FilledButton.styleFrom(
                                              backgroundColor: SajjilTheme.emeraldDark,
                                              foregroundColor: Colors.white,
                                            ),
                                            onPressed: () => _openCourse(c),
                                            icon: const Icon(Icons.open_in_new_rounded, size: 17),
                                            label: Text(ar ? 'التفاصيل والتسجيل' : 'Details & Register'),
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
                  ),
          ),
        ],
      ),
    );
  }
}

class _Tag extends StatelessWidget {
  final String label;
  final Color color;
  const _Tag({required this.label, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(99),
      ),
      child: Text(label, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: color)),
    );
  }
}
