import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../core/i18n.dart';
import '../core/theme.dart';
import '../services/ad_service.dart';

/// Gentle, non-intrusive floating ad card shown on app open:
///   - Big instant close button (`✕`) — zero forced wait!
///   - Supports cached Text, Image, or Video (hard-capped at 10 seconds!)
///   - Tapping the image, video, or button opens the link immediately
///   - Dismissing hides this ad ID forever on the device
Future<void> showNonIntrusiveAd(BuildContext context, SajjilAd ad) async {
  if (!context.mounted) return;
  await showModalBottomSheet<void>(
    context: context,
    isDismissible: true,
    enableDrag: true,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    builder: (ctx) => _AdCardSheet(ad: ad),
  );
  await AdService.dismiss(ad.id);
}

class _AdCardSheet extends StatefulWidget {
  final SajjilAd ad;
  const _AdCardSheet({required this.ad});

  @override
  State<_AdCardSheet> createState() => _AdCardSheetState();
}

class _AdCardSheetState extends State<_AdCardSheet> {
  VideoPlayerController? _vc;
  bool _muted = true;
  double _progress = 0;
  Timer? _capTimer;

  @override
  void initState() {
    super.initState();
    if (widget.ad.type == 'video' && widget.ad.localPath.isNotEmpty) {
      _initVideo();
    }
  }

  Future<void> _initVideo() async {
    final file = File(widget.ad.localPath);
    if (!file.existsSync()) return;
    try {
      final vc = VideoPlayerController.file(file);
      await vc.initialize();
      await vc.setVolume(0);
      await vc.setLooping(false);
      await vc.play();
      if (!mounted) {
        await vc.dispose();
        return;
      }
      setState(() => _vc = vc);

      final maxMs = widget.ad.maxSec * 1000;
      _capTimer = Timer.periodic(const Duration(milliseconds: 120), (t) {
        if (!mounted || _vc == null) {
          t.cancel();
          return;
        }
        final pos = _vc!.value.position.inMilliseconds;
        final dur = _vc!.value.duration.inMilliseconds;
        final effectiveCap = (dur > 0 && dur < maxMs) ? dur : maxMs;
        if (pos >= effectiveCap) {
          _vc!.seekTo(Duration.zero);
          _vc!.play();
          setState(() => _progress = 1);
        } else {
          setState(() => _progress = (pos / effectiveCap).clamp(0.0, 1.0));
        }
      });
    } catch (_) {}
  }

  @override
  void dispose() {
    _capTimer?.cancel();
    _vc?.dispose();
    super.dispose();
  }

  Future<void> _handleTapLink() async {
    if (!widget.ad.hasValidLink) return;
    await AdService.dismiss(widget.ad.id);
    if (mounted) Navigator.pop(context);
    await AdService.openLink(widget.ad.linkUrl);
  }

  @override
  Widget build(BuildContext context) {
    final ar = appLang.value == 'ar';
    final ad = widget.ad;
    final hasFile = ad.localPath.isNotEmpty && File(ad.localPath).existsSync();

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        child: Material(
          color: Theme.of(context).colorScheme.surface,
          borderRadius: BorderRadius.circular(22),
          clipBehavior: Clip.antiAlias,
          elevation: 8,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Clean minimal header with instant close button
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 10, 8, 6),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                      decoration: BoxDecoration(
                        color: SajjilTheme.emerald.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(99),
                      ),
                      child: Text(
                        ar ? 'إعلان' : 'Sponsored',
                        style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: SajjilTheme.emerald),
                      ),
                    ),
                    const Spacer(),
                    IconButton(
                      tooltip: ar ? 'إغلاق' : 'Close',
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.close_rounded, size: 22),
                    ),
                  ],
                ),
              ),

              // Media (Image or <=10s Video) — tap opens link immediately!
              if (ad.type == 'image' && hasFile)
                GestureDetector(
                  onTap: ad.hasValidLink ? _handleTapLink : null,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 280),
                    child: Image.file(
                      File(ad.localPath),
                      width: double.infinity,
                      fit: BoxFit.cover,
                    ),
                  ),
                ),

              if (ad.type == 'video' && _vc != null && _vc!.value.isInitialized)
                GestureDetector(
                  onTap: ad.hasValidLink ? _handleTapLink : null,
                  child: Stack(
                    alignment: Alignment.bottomCenter,
                    children: [
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 280),
                        child: AspectRatio(
                          aspectRatio: _vc!.value.aspectRatio > 0 ? _vc!.value.aspectRatio : 16 / 9,
                          child: VideoPlayer(_vc!),
                        ),
                      ),
                      Positioned(
                        top: 8,
                        left: 8,
                        child: Material(
                          color: Colors.black54,
                          borderRadius: BorderRadius.circular(99),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(99),
                            onTap: () {
                              final next = !_muted;
                              _vc!.setVolume(next ? 0 : 1);
                              setState(() => _muted = next);
                            },
                            child: Padding(
                              padding: const EdgeInsets.all(6),
                              child: Icon(
                                _muted ? Icons.volume_off_rounded : Icons.volume_up_rounded,
                                color: Colors.white,
                                size: 18,
                              ),
                            ),
                          ),
                        ),
                      ),
                      Positioned(
                        top: 8,
                        right: 8,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(99)),
                          child: Text(
                            appLang.value == 'ar' ? 'حتى ${ad.maxSec} ث' : 'up to ${ad.maxSec}s',
                            style: const TextStyle(color: Colors.white, fontSize: 10.5, fontWeight: FontWeight.w700),
                          ),
                        ),
                      ),
                      LinearProgressIndicator(
                        value: _progress,
                        minHeight: 3.5,
                        color: SajjilTheme.emerald,
                        backgroundColor: Colors.black26,
                      ),
                    ],
                  ),
                ),

              // Optional text + action row
              if (ad.text.isNotEmpty || ad.hasValidLink)
                Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (ad.text.isNotEmpty)
                        GestureDetector(
                          onTap: ad.hasValidLink ? _handleTapLink : null,
                          child: Text(
                            ad.text,
                            textAlign: TextAlign.center,
                            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, height: 1.45),
                          ),
                        ),
                      if (ad.hasValidLink) ...[
                        const SizedBox(height: 10),
                        FilledButton.icon(
                          onPressed: _handleTapLink,
                          style: FilledButton.styleFrom(
                            backgroundColor: SajjilTheme.emeraldDark,
                            foregroundColor: Colors.white,
                          ),
                          icon: const Icon(Icons.open_in_new_rounded, size: 18),
                          label: Text(ar ? 'افتح الرابط' : 'Open Link'),
                        ),
                      ],
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
