import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/i18n.dart';
import '../core/theme.dart';
import '../services/report_service.dart';

/// Shows an interactive in-app viewer for BOTH real PDF pages (via native Android
/// `PdfRenderer`) AND crisp formatted table preview — so doctors never get kicked
/// out of Sajjil or fail when no external PDF/Excel viewer app is installed.
Future<void> showReportViewerSheet(
  BuildContext context, {
  required String title,
  required List<String> headers,
  required List<List<String>> rows,
  String? filePath,
  bool isPdf = false,
}) async {
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) => _ReportViewerSheet(
      title: title,
      headers: headers,
      rows: rows,
      filePath: filePath,
      isPdf: isPdf,
    ),
  );
}

class _ReportViewerSheet extends StatefulWidget {
  final String title;
  final List<String> headers;
  final List<List<String>> rows;
  final String? filePath;
  final bool isPdf;

  const _ReportViewerSheet({
    required this.title,
    required this.headers,
    required this.rows,
    this.filePath,
    required this.isPdf,
  });

  @override
  State<_ReportViewerSheet> createState() => _ReportViewerSheetState();
}

class _ReportViewerSheetState extends State<_ReportViewerSheet> {
  static const _channel = MethodChannel('com.sajjil.sajjil/pdf_preview');
  bool _showPdfPages = false;
  int _pageCount = 0;
  final Map<int, Uint8List> _renderedPages = {};
  bool _loadingPdf = false;
  String? _pdfError;

  @override
  void initState() {
    super.initState();
    _showPdfPages = widget.isPdf && !kIsWeb && Platform.isAndroid && (widget.filePath?.isNotEmpty ?? false);
    if (_showPdfPages) {
      _loadPdfMeta();
    }
  }

  Future<void> _loadPdfMeta() async {
    final path = widget.filePath;
    if (path == null || path.isEmpty) return;
    setState(() {
      _loadingPdf = true;
      _pdfError = null;
    });
    try {
      final count = await _channel.invokeMethod<int>('getPageCount', {'path': path}) ?? 0;
      if (count <= 0) {
        if (mounted) {
          setState(() {
            _loadingPdf = false;
            _showPdfPages = false;
          });
        }
        return;
      }
      if (mounted) setState(() => _pageCount = count);
      final toLoad = count < 4 ? count : 4;
      for (var i = 0; i < toLoad; i++) {
        await _renderPage(i);
      }
      if (mounted) setState(() => _loadingPdf = false);
    } catch (e) {
      if (mounted) {
        setState(() {
          _loadingPdf = false;
          _pdfError = '$e';
          _showPdfPages = false;
        });
      }
    }
  }

  Future<void> _renderPage(int idx) async {
    if (_renderedPages.containsKey(idx)) return;
    final path = widget.filePath;
    if (path == null || path.isEmpty) return;
    try {
      final bytes = await _channel.invokeMethod<Uint8List>('renderPage', {
        'path': path,
        'page': idx,
        'width': 1080,
      });
      if (bytes != null && bytes.isNotEmpty && mounted) {
        setState(() => _renderedPages[idx] = bytes);
      }
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final ar = appLang.value == 'ar';
    final hasTable = widget.headers.isNotEmpty;
    final hasAndroidPdf = widget.isPdf && !kIsWeb && Platform.isAndroid && _pageCount > 0 && _pdfError == null;

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.84,
      minChildSize: 0.45,
      maxChildSize: 0.96,
      builder: (ctx, sc) => SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: (widget.isPdf ? SajjilTheme.crimson : SajjilTheme.emerald).withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(
                      widget.isPdf ? Icons.picture_as_pdf_rounded : Icons.table_view_rounded,
                      color: widget.isPdf ? SajjilTheme.crimson : SajjilTheme.emerald,
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w900)),
                        Text(
                          hasAndroidPdf
                              ? (ar ? '$_pageCount صفحة PDF • ${widget.rows.length} صف' : '$_pageCount PDF pages • ${widget.rows.length} rows')
                              : (ar ? '${widget.rows.length} صف • محفوظ محليًا على جهازك' : '${widget.rows.length} rows • Saved locally'),
                          style: TextStyle(fontSize: 11.5, color: Theme.of(ctx).colorScheme.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                  if (widget.filePath != null && widget.filePath!.isNotEmpty)
                    SizedBox(
                      height: 36,
                      child: FilledButton.tonalIcon(
                        style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 12)),
                        onPressed: () async {
                          final ok = await ReportService.shareReportFile(
                            filePath: widget.filePath!,
                            title: widget.title,
                            isPdf: widget.isPdf,
                          );
                          if (!ok && ctx.mounted) {
                            ScaffoldMessenger.of(ctx).showSnackBar(
                              SnackBar(content: Text(ar ? 'مفيش تطبيق فتح خارجي — التقرير جاهز قدامك هنا.' : 'No external viewer available — view it here.')),
                            );
                          }
                        },
                        icon: const Icon(Icons.share_rounded, size: 16),
                        label: Text(ar ? 'مشاركة' : 'Share', style: const TextStyle(fontSize: 12)),
                      ),
                    ),
                ],
              ),
            ),
            if (hasAndroidPdf && hasTable)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: SegmentedButton<bool>(
                  style: const ButtonStyle(visualDensity: VisualDensity.compact),
                  segments: [
                    ButtonSegment(value: true, icon: const Icon(Icons.article_outlined, size: 16), label: Text(ar ? 'صفحات PDF' : 'PDF Pages')),
                    ButtonSegment(value: false, icon: const Icon(Icons.table_chart_outlined, size: 16), label: Text(ar ? 'جدول البيانات' : 'Data Table')),
                  ],
                  selected: {_showPdfPages},
                  onSelectionChanged: (s) => setState(() => _showPdfPages = s.first),
                ),
              ),
            const Divider(height: 1),
            Expanded(
              child: _loadingPdf
                  ? const Center(child: CircularProgressIndicator())
                  : (_showPdfPages && hasAndroidPdf)
                      ? ListView.builder(
                          controller: sc,
                          padding: const EdgeInsets.all(12),
                          itemCount: _pageCount,
                          itemBuilder: (_, idx) {
                            final img = _renderedPages[idx];
                            if (img == null) {
                              _renderPage(idx);
                              return Card(
                                margin: const EdgeInsets.only(bottom: 12),
                                child: SizedBox(
                                  height: 260,
                                  child: Center(child: Text(ar ? 'جاري عرض صفحة ${idx + 1}...' : 'Loading page ${idx + 1}...')),
                                ),
                              );
                            }
                            return Card(
                              margin: const EdgeInsets.only(bottom: 12),
                              clipBehavior: Clip.antiAlias,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  InteractiveViewer(
                                    minScale: 1.0,
                                    maxScale: 3.5,
                                    child: Image.memory(img, fit: BoxFit.fitWidth),
                                  ),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                                    color: Theme.of(ctx).colorScheme.surfaceContainerHighest.withValues(alpha: 0.4),
                                    child: Text(
                                      ar ? 'صفحة ${idx + 1} من $_pageCount' : 'Page ${idx + 1} of $_pageCount',
                                      textAlign: TextAlign.center,
                                      style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
                                    ),
                                  ),
                                ],
                              ),
                            );
                          },
                        )
                      : (!hasTable
                          ? Center(child: Text(ar ? 'اضغط «مشاركة» لفتح الملف.' : 'Tap Share to open.'))
                          : SingleChildScrollView(
                              controller: sc,
                              padding: const EdgeInsets.all(12),
                              child: SingleChildScrollView(
                                scrollDirection: Axis.horizontal,
                                child: DataTable(
                                  headingRowColor: WidgetStatePropertyAll(SajjilTheme.cobalt.withValues(alpha: 0.14)),
                                  dataRowMinHeight: 36,
                                  dataRowMaxHeight: 54,
                                  columnSpacing: 16,
                                  columns: widget.headers
                                      .map((h) => DataColumn(label: Text(h, style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 12))))
                                      .toList(),
                                  rows: widget.rows
                                      .take(150)
                                      .map(
                                        (r) => DataRow(
                                          cells: List.generate(
                                            widget.headers.length,
                                            (c) => DataCell(
                                              ConstrainedBox(
                                                constraints: const BoxConstraints(maxWidth: 185),
                                                child: Text(c < r.length ? r[c] : '', overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12)),
                                              ),
                                            ),
                                          ),
                                        ),
                                      )
                                      .toList(),
                                ),
                              ),
                            )),
            ),
          ],
        ),
      ),
    );
  }
}
