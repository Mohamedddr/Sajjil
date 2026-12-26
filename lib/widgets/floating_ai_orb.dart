import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/i18n.dart';
import '../data/local_db.dart';
import '../features/professor/ai_assistant_page.dart';

/// Global navigator key so the floating Prof mascot can open the assistant from ANY screen.
final GlobalKey<NavigatorState> sajjilNavKey = GlobalKey<NavigatorState>();

/// Controls whether the floating Prof orb is allowed (professor/assistant only).
final ValueNotifier<bool> aiOrbRoleAllowed = ValueNotifier<bool>(false);

/// User preference toggle in Settings (ON by default for doctors/assistants).
final ValueNotifier<bool> aiOrbEnabled = ValueNotifier<bool>(true);

/// Automatically hides the orb while the user is already inside AiAssistantPage.
final ValueNotifier<bool> aiOrbInChat = ValueNotifier<bool>(false);

/// Completely reinvented "Prof" companion mascot:
/// Cute animated Kawaii Scholar Owl ("البومة بروف") inside a glossy squircle capsule —
/// with a tilted graduation cap, swaying golden tassel, tufted owl ears, glowing cheeks,
/// big dual-sparkle eyes, cute diamond beak, and warm spark emblem.
class ProfMascotAvatar extends StatelessWidget {
  final double size;
  final double blinkT; // 0..1 animation phase; brief happy blink near 0.93..1.0
  const ProfMascotAvatar({super.key, this.size = 54, this.blinkT = 0.0});

  @override
  Widget build(BuildContext context) {
    final isBlinking = blinkT > 0.92;
    final sway = math.sin(blinkT * math.pi * 2) * 0.06;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(size * 0.34),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF0F172A), Color(0xFF1D4ED8), Color(0xFF6D28D9)],
        ),
        border: Border.all(
          color: const Color(0xFF38BDF8).withValues(alpha: 0.72),
          width: math.max(1.5, size * 0.032),
        ),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF3B82F6).withValues(alpha: 0.32),
            blurRadius: size * 0.22,
            offset: Offset(0, size * 0.08),
          ),
        ],
      ),
      child: CustomPaint(
        painter: _ProfMascotPainter(isBlinking: isBlinking, sway: sway),
      ),
    );
  }
}

class _ProfMascotPainter extends CustomPainter {
  final bool isBlinking;
  final double sway;
  const _ProfMascotPainter({required this.isBlinking, this.sway = 0});

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    // 1. Subtle Ambient Glow Ring Behind Owl
    final glowPaint = Paint()
      ..shader = RadialGradient(
        colors: [
          const Color(0xFF2DD4BF).withValues(alpha: 0.26),
          const Color(0xFF38BDF8).withValues(alpha: 0.0),
        ],
      ).createShader(Rect.fromCircle(center: Offset(w * 0.5, h * 0.58), radius: w * 0.44));
    canvas.drawCircle(Offset(w * 0.5, h * 0.58), w * 0.44, glowPaint);

    // 2. Cute Mini Flapping Wings
    final wingPaint = Paint()..color = const Color(0xFF1E293B);
    canvas.save();
    canvas.translate(w * 0.17, h * 0.64);
    canvas.rotate(0.28 + sway * 1.4);
    canvas.drawOval(Rect.fromCenter(center: Offset.zero, width: w * 0.18, height: h * 0.26), wingPaint);
    canvas.restore();

    canvas.save();
    canvas.translate(w * 0.83, h * 0.64);
    canvas.rotate(-0.28 - sway * 1.4);
    canvas.drawOval(Rect.fromCenter(center: Offset.zero, width: w * 0.18, height: h * 0.26), wingPaint);
    canvas.restore();

    // 3. Chubby Owl Body / Head Dome + Ear Tufts
    final bodyPaint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Color(0xFF38BDF8), Color(0xFF2563EB)],
      ).createShader(Rect.fromLTWH(w * 0.15, h * 0.24, w * 0.70, h * 0.66));

    // Ear tufts left & right
    final leftTuft = Path()
      ..moveTo(w * 0.22, h * 0.40)
      ..lineTo(w * 0.18, h * 0.24)
      ..lineTo(w * 0.34, h * 0.31)
      ..close();
    final rightTuft = Path()
      ..moveTo(w * 0.78, h * 0.40)
      ..lineTo(w * 0.82, h * 0.24)
      ..lineTo(w * 0.66, h * 0.31)
      ..close();
    canvas.drawPath(leftTuft, Paint()..color = const Color(0xFF0EA5E9));
    canvas.drawPath(rightTuft, Paint()..color = const Color(0xFF0EA5E9));

    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset(w * 0.50, h * 0.58), width: w * 0.64, height: h * 0.56),
        Radius.circular(w * 0.28),
      ),
      bodyPaint,
    );

    // Soft Cream Belly Shield + Tiny Gold Sparkle Bowtie
    canvas.drawOval(
      Rect.fromCenter(center: Offset(w * 0.50, h * 0.77), width: w * 0.38, height: h * 0.22),
      Paint()..color = const Color(0xFFE0F2FE).withValues(alpha: 0.92),
    );
    final bowtie = Path()
      ..moveTo(w * 0.50, h * 0.73)
      ..lineTo(w * 0.43, h * 0.70)
      ..lineTo(w * 0.43, h * 0.76)
      ..close()
      ..moveTo(w * 0.50, h * 0.73)
      ..lineTo(w * 0.57, h * 0.70)
      ..lineTo(w * 0.57, h * 0.76)
      ..close();
    canvas.drawPath(bowtie, Paint()..color = const Color(0xFFF59E0B));

    // 4. Owl Facial Mask (Double overlapping snowy circles)
    final faceMask = Paint()..color = const Color(0xFFF8FAFC);
    final leftEyePos = Offset(w * 0.37, h * 0.52);
    final rightEyePos = Offset(w * 0.63, h * 0.52);
    canvas.drawCircle(leftEyePos, w * 0.145, faceMask);
    canvas.drawCircle(rightEyePos, w * 0.145, faceMask);

    // Subtle Round Gold Glasses Bridge & Rims
    final rimPaint = Paint()
      ..color = const Color(0xFFFBBF24)
      ..strokeWidth = math.max(1.2, w * 0.028)
      ..style = PaintingStyle.stroke;
    canvas.drawCircle(leftEyePos, w * 0.15, rimPaint);
    canvas.drawCircle(rightEyePos, w * 0.15, rimPaint);
    canvas.drawLine(Offset(w * 0.48, h * 0.51), Offset(w * 0.52, h * 0.51), rimPaint);

    // Rosy Peach Cheeks
    final cheekPaint = Paint()..color = const Color(0xFFFB7185).withValues(alpha: 0.42);
    canvas.drawOval(Rect.fromCenter(center: Offset(w * 0.27, h * 0.63), width: w * 0.11, height: h * 0.06), cheekPaint);
    canvas.drawOval(Rect.fromCenter(center: Offset(w * 0.73, h * 0.63), width: w * 0.11, height: h * 0.06), cheekPaint);

    // 5. Eyes (Glossy Big Irises + Catchlights vs Happy Curved Blink)
    if (isBlinking) {
      final blinkPaint = Paint()
        ..color = const Color(0xFF0F172A)
        ..strokeWidth = math.max(1.8, w * 0.042)
        ..strokeCap = StrokeCap.round
        ..style = PaintingStyle.stroke;
      for (final p in [leftEyePos, rightEyePos]) {
        canvas.drawArc(
          Rect.fromCenter(center: Offset(p.dx, p.dy + w * 0.02), width: w * 0.14, height: w * 0.09),
          math.pi + 0.25,
          math.pi - 0.5,
          false,
          blinkPaint,
        );
      }
    } else {
      final irisPaint = Paint()..color = const Color(0xFF0F172A);
      final catchMain = Paint()..color = Colors.white;
      final catchSub = Paint()..color = const Color(0xFF38BDF8);
      for (final p in [leftEyePos, rightEyePos]) {
        canvas.drawCircle(p, w * 0.078, irisPaint);
        canvas.drawCircle(Offset(p.dx - w * 0.024, p.dy - w * 0.024), w * 0.026, catchMain);
        canvas.drawCircle(Offset(p.dx + w * 0.024, p.dy + w * 0.022), w * 0.013, catchSub);
      }
    }

    // Cute Golden Diamond Beak
    final beak = Path()
      ..moveTo(w * 0.50, h * 0.55)
      ..lineTo(w * 0.555, h * 0.61)
      ..lineTo(w * 0.50, h * 0.655)
      ..lineTo(w * 0.445, h * 0.61)
      ..close();
    canvas.drawPath(beak, Paint()..color = const Color(0xFFF59E0B));

    // 6. Jaunty Tilted Scholar Cap + Golden Tassel
    canvas.save();
    canvas.translate(w * 0.52, h * 0.22);
    canvas.rotate(0.14 + sway * 0.7);
    final capDark = Paint()..color = const Color(0xFF0F172A);
    final capRim = Paint()
      ..color = const Color(0xFF38BDF8)
      ..strokeWidth = math.max(1.0, w * 0.018)
      ..style = PaintingStyle.stroke;
    final capDiamond = Path()
      ..moveTo(0, -h * 0.11)
      ..lineTo(w * 0.25, -h * 0.02)
      ..lineTo(0, h * 0.06)
      ..lineTo(-w * 0.25, -h * 0.02)
      ..close();
    canvas.drawPath(capDiamond, capDark);
    canvas.drawPath(capDiamond, capRim);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset(0, h * 0.065), width: w * 0.24, height: h * 0.07),
        Radius.circular(w * 0.025),
      ),
      capDark,
    );
    // Golden Tassel swaying cleanly
    final tasselPaint = Paint()
      ..color = const Color(0xFFFBBF24)
      ..strokeWidth = math.max(1.4, w * 0.032)
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    canvas.drawLine(Offset(w * 0.22, -h * 0.01), Offset(w * 0.27, h * 0.14), tasselPaint);
    canvas.drawCircle(Offset(w * 0.27, h * 0.155), math.max(1.6, w * 0.034), Paint()..color = const Color(0xFFF59E0B));
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _ProfMascotPainter oldDelegate) =>
      oldDelegate.isBlinking != isBlinking || (oldDelegate.sway - sway).abs() > 0.005;
}

/// Cute, glowing, draggable floating Prof mascot orb that snaps cleanly to edges
/// and stays synced with SQLite position across restarts.
class FloatingAiOrbHost extends StatefulWidget {
  final Widget child;
  const FloatingAiOrbHost({super.key, required this.child});

  @override
  State<FloatingAiOrbHost> createState() => _FloatingAiOrbHostState();
}

class _FloatingAiOrbHostState extends State<FloatingAiOrbHost> with TickerProviderStateMixin {
  static const double _size = 58;
  static const double _edgePad = 10;

  bool _onRight = true;
  double _yFrac = 0.72;
  Offset? _dragPos;
  bool _dragging = false;
  late final AnimationController _pulse;

  @override
  void initState() {
    super.initState();
    _pulse = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 3400),
    )..repeat();
    _restorePos();
  }

  Future<void> _restorePos() async {
    try {
      final enabled = await LocalDb.getKv('ai_orb_enabled');
      if (enabled != null) aiOrbEnabled.value = enabled == '1';
      final side = await LocalDb.getKv('ai_orb_right');
      final yf = double.tryParse((await LocalDb.getKv('ai_orb_y')) ?? '');
      if (mounted) {
        setState(() {
          if (side != null) _onRight = side == '1';
          if (yf != null) _yFrac = yf.clamp(0.14, 0.84);
        });
      }
    } catch (_) {}
  }

  Future<void> _savePos() async {
    try {
      await LocalDb.setKv('ai_orb_right', _onRight ? '1' : '0');
      await LocalDb.setKv('ai_orb_y', _yFrac.toStringAsFixed(3));
    } catch (_) {}
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  void _openAssistant() {
    final nav = sajjilNavKey.currentState;
    if (nav == null || aiOrbInChat.value) return;
    HapticFeedback.lightImpact();
    nav.push(MaterialPageRoute(builder: (_) => const AiAssistantPage()));
  }

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final w = mq.size.width;
    final h = mq.size.height;
    final topMin = mq.padding.top + 64;
    final botMax = h - mq.padding.bottom - mq.viewInsets.bottom - _size - 24;
    final safeBot = botMax > topMin ? botMax : topMin;

    final snappedX = _onRight ? (w - _size - _edgePad) : _edgePad;
    final snappedY = (h * _yFrac).clamp(topMin, safeBot);

    final curX = _dragPos?.dx ?? snappedX;
    final curY = (_dragPos?.dy ?? snappedY).clamp(topMin, safeBot);

    return Stack(
      children: [
        widget.child,
        ValueListenableBuilder<bool>(
          valueListenable: aiOrbRoleAllowed,
          builder: (_, allowed, __) => ValueListenableBuilder<bool>(
            valueListenable: aiOrbEnabled,
            builder: (_, enabled, __) => ValueListenableBuilder<bool>(
              valueListenable: aiOrbInChat,
              builder: (_, inChat, __) {
                if (!allowed || !enabled || inChat || mq.viewInsets.bottom > 100) {
                  return const SizedBox.shrink();
                }
                final ar = appLang.value == 'ar';
                return AnimatedPositioned(
                  duration: _dragging ? Duration.zero : const Duration(milliseconds: 280),
                  curve: Curves.easeOutBack,
                  left: curX,
                  top: curY,
                  child: GestureDetector(
                    onTap: _openAssistant,
                    onPanStart: (_) {
                      setState(() {
                        _dragging = true;
                        _dragPos = Offset(curX, curY);
                      });
                    },
                    onPanUpdate: (d) {
                      final next = (_dragPos ?? Offset(curX, curY)) + d.delta;
                      setState(() {
                        _dragPos = Offset(
                          next.dx.clamp(4.0, w - _size - 4.0),
                          next.dy.clamp(topMin, safeBot),
                        );
                      });
                    },
                    onPanEnd: (_) {
                      final p = _dragPos ?? Offset(curX, curY);
                      setState(() {
                        _onRight = (p.dx + _size / 2) >= (w / 2);
                        _yFrac = (p.dy / (h > 0 ? h : 1)).clamp(0.14, 0.84);
                        _dragPos = null;
                        _dragging = false;
                      });
                      HapticFeedback.selectionClick();
                      _savePos();
                    },
                    child: Semantics(
                      label: ar ? 'Prof — المساعد الذكي' : 'Prof — Smart Assistant',
                      button: true,
                      child: AnimatedBuilder(
                        animation: _pulse,
                        builder: (_, __) {
                          final wave = (math.sin(_pulse.value * math.pi * 2) + 1) / 2;
                          final scale = _dragging ? 1.09 : (1.0 + wave * 0.04);
                          final bobDy = _dragging ? 0.0 : -wave * 3.0;
                          return Transform.translate(
                            offset: Offset(0, bobDy),
                            child: Transform.scale(
                              scale: scale,
                              child: Stack(
                                clipBehavior: Clip.none,
                                alignment: Alignment.center,
                                children: [
                                  Container(
                                    width: _size,
                                    height: _size,
                                    decoration: BoxDecoration(
                                      borderRadius: BorderRadius.circular(_size * 0.34),
                                      boxShadow: [
                                        BoxShadow(
                                          color: const Color(0xFF2563EB).withValues(alpha: 0.34 + wave * 0.18),
                                          blurRadius: _dragging ? 20 : 14,
                                          spreadRadius: _dragging ? 2 : 0.5,
                                        ),
                                        const BoxShadow(
                                          color: Color(0x45000000),
                                          blurRadius: 10,
                                          offset: Offset(0, 4),
                                        ),
                                      ],
                                    ),
                                    child: ProfMascotAvatar(size: _size, blinkT: _pulse.value),
                                  ),
                                  Positioned(
                                    bottom: -6,
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1.5),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFF0F172A),
                                        borderRadius: BorderRadius.circular(99),
                                        border: Border.all(color: const Color(0xFF38BDF8), width: 1),
                                      ),
                                      child: const Text(
                                        '✦ Prof',
                                        style: TextStyle(
                                          color: Colors.white,
                                          fontSize: 9.2,
                                          fontWeight: FontWeight.w900,
                                          letterSpacing: 0.2,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}
