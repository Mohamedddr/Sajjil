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

/// Playful, expressive "Prof" mascot avatar:
///   - Electric Cobalt -> Royal Violet gradient (no dark green)
///   - Mini graduation cap + golden amber tassel + smart round glasses + blinking eyes!
class ProfMascotAvatar extends StatelessWidget {
  final double size;
  final double blinkT; // 0..1 animation phase; brief blink near 0.94..1.0
  const ProfMascotAvatar({super.key, this.size = 54, this.blinkT = 0.0});

  @override
  Widget build(BuildContext context) {
    final isBlinking = blinkT > 0.93;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF0EA5E9), Color(0xFF2563EB), Color(0xFF7C3AED)],
        ),
        border: Border.all(color: Colors.white.withValues(alpha: 0.85), width: math.max(1.4, size * 0.03)),
      ),
      child: CustomPaint(
        painter: _ProfMascotPainter(isBlinking: isBlinking),
      ),
    );
  }
}

class _ProfMascotPainter extends CustomPainter {
  final bool isBlinking;
  const _ProfMascotPainter({required this.isBlinking});

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    // Graduation Cap (mortarboard diamond + base)
    final capPaint = Paint()..color = const Color(0xFF0F172A);
    final capDiamond = Path()
      ..moveTo(w * 0.50, h * 0.13)
      ..lineTo(w * 0.80, h * 0.25)
      ..lineTo(w * 0.50, h * 0.35)
      ..lineTo(w * 0.20, h * 0.25)
      ..close();
    canvas.save();
    canvas.translate(w * 0.50, h * 0.24);
    canvas.rotate(-0.08);
    canvas.translate(-w * 0.50, -h * 0.24);
    canvas.drawPath(capDiamond, capPaint);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset(w * 0.50, h * 0.33), width: w * 0.34, height: h * 0.08),
        Radius.circular(w * 0.03),
      ),
      capPaint,
    );
    // Golden Tassel
    final tasselPaint = Paint()
      ..color = const Color(0xFFF59E0B)
      ..strokeWidth = math.max(1.5, w * 0.038)
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    canvas.drawLine(Offset(w * 0.77, h * 0.26), Offset(w * 0.81, h * 0.42), tasselPaint);
    canvas.drawCircle(Offset(w * 0.81, h * 0.44), math.max(1.8, w * 0.042), Paint()..color = const Color(0xFFFBBF24));
    canvas.restore();

    // Cute Warm Blush Cheeks
    final cheekPaint = Paint()..color = const Color(0xFFFB7185).withValues(alpha: 0.45);
    canvas.drawOval(Rect.fromCenter(center: Offset(w * 0.27, h * 0.65), width: w * 0.13, height: h * 0.07), cheekPaint);
    canvas.drawOval(Rect.fromCenter(center: Offset(w * 0.73, h * 0.65), width: w * 0.13, height: h * 0.07), cheekPaint);

    // Round Glasses Frames
    final glassesPaint = Paint()
      ..color = Colors.white
      ..strokeWidth = math.max(1.5, w * 0.042)
      ..style = PaintingStyle.stroke;
    final leftLens = Offset(w * 0.37, h * 0.54);
    final rightLens = Offset(w * 0.63, h * 0.54);
    final r = w * 0.115;
    canvas.drawCircle(leftLens, r, glassesPaint);
    canvas.drawCircle(rightLens, r, glassesPaint);
    canvas.drawLine(Offset(leftLens.dx + r, h * 0.54), Offset(rightLens.dx - r, h * 0.54), glassesPaint);

    // Eyebrows (expressive curved arches above glasses)
    final browPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.85)
      ..strokeWidth = math.max(1.2, w * 0.032)
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    canvas.drawArc(
      Rect.fromCenter(center: Offset(leftLens.dx, leftLens.dy - r * 0.95), width: r * 1.15, height: r * 0.6),
      math.pi + 0.35,
      math.pi - 0.7,
      false,
      browPaint,
    );
    canvas.drawArc(
      Rect.fromCenter(center: Offset(rightLens.dx, rightLens.dy - r * 0.95), width: r * 1.15, height: r * 0.6),
      math.pi + 0.35,
      math.pi - 0.7,
      false,
      browPaint,
    );

    // Eyes (happy curved blinking lids vs cute warm glossy anime-style irises)
    if (isBlinking) {
      final blinkPaint = Paint()
        ..color = Colors.white
        ..strokeWidth = math.max(1.8, w * 0.044)
        ..strokeCap = StrokeCap.round
        ..style = PaintingStyle.stroke;
      canvas.drawArc(
        Rect.fromCenter(center: Offset(leftLens.dx, leftLens.dy + r * 0.14), width: r * 1.0, height: r * 0.65),
        math.pi + 0.25,
        math.pi - 0.5,
        false,
        blinkPaint,
      );
      canvas.drawArc(
        Rect.fromCenter(center: Offset(rightLens.dx, rightLens.dy + r * 0.14), width: r * 1.0, height: r * 0.65),
        math.pi + 0.25,
        math.pi - 0.5,
        false,
        blinkPaint,
      );
    } else {
      final scleraPaint = Paint()..color = Colors.white.withValues(alpha: 0.96);
      final irisPaint = Paint()..color = const Color(0xFF0F172A);
      final catchMain = Paint()..color = Colors.white;
      final catchSub = Paint()..color = const Color(0xFF7DD3FC);

      for (final c in [leftLens, rightLens]) {
        canvas.drawCircle(c, w * 0.068, scleraPaint);
        canvas.drawCircle(Offset(c.dx + w * 0.004, c.dy + w * 0.006), w * 0.048, irisPaint);
        canvas.drawCircle(Offset(c.dx - w * 0.018, c.dy - w * 0.016), w * 0.019, catchMain);
        canvas.drawCircle(Offset(c.dx + w * 0.020, c.dy + w * 0.018), w * 0.010, catchSub);
      }
    }

    // Playful Smile / Mini Mustache curve
    final smilePaint = Paint()
      ..color = Colors.white
      ..strokeWidth = math.max(1.5, w * 0.042)
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    final smileRect = Rect.fromCenter(center: Offset(w * 0.50, h * 0.70), width: w * 0.24, height: h * 0.14);
    canvas.drawArc(smileRect, 0.2, math.pi - 0.4, false, smilePaint);
  }

  @override
  bool shouldRepaint(covariant _ProfMascotPainter oldDelegate) => oldDelegate.isBlinking != isBlinking;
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
                                      shape: BoxShape.circle,
                                      boxShadow: [
                                        BoxShadow(
                                          color: const Color(0xFF2563EB).withValues(alpha: 0.35 + wave * 0.2),
                                          blurRadius: _dragging ? 22 : 16,
                                          spreadRadius: _dragging ? 3 : 1,
                                        ),
                                        const BoxShadow(
                                          color: Color(0x55000000),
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
                                        'Prof',
                                        style: TextStyle(
                                          color: Colors.white,
                                          fontSize: 9.5,
                                          fontWeight: FontWeight.w900,
                                          letterSpacing: 0.3,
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
