import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/i18n.dart';
import '../core/theme.dart';
import '../data/local_db.dart';
import '../features/professor/ai_assistant_page.dart';

/// Global navigator key so the floating AI orb can open the assistant from ANY screen.
final GlobalKey<NavigatorState> sajjilNavKey = GlobalKey<NavigatorState>();

/// Controls whether the floating AI orb is allowed (professor/assistant only).
final ValueNotifier<bool> aiOrbRoleAllowed = ValueNotifier<bool>(false);

/// User preference toggle in Settings (ON by default for doctors/assistants).
final ValueNotifier<bool> aiOrbEnabled = ValueNotifier<bool>(true);

/// Automatically hides the orb while the user is already inside AiAssistantPage.
final ValueNotifier<bool> aiOrbInChat = ValueNotifier<bool>(false);

/// Cute, glowing, draggable floating AI orb (like Messenger chat head) that:
///   - Appears across EVERY doctor/assistant screen
///   - Smoothly snaps to the nearest left or right edge when released
///   - Remembers its vertical position and side in SQLite across restarts
///   - Stays completely above the keyboard and inside SafeArea
class FloatingAiOrbHost extends StatefulWidget {
  final Widget child;
  const FloatingAiOrbHost({super.key, required this.child});

  @override
  State<FloatingAiOrbHost> createState() => _FloatingAiOrbHostState();
}

class _FloatingAiOrbHostState extends State<FloatingAiOrbHost> with TickerProviderStateMixin {
  static const double _size = 54;
  static const double _edgePad = 10;

  bool _onRight = true; // default right/end side
  double _yFrac = 0.72; // relative vertical fraction of screen height
  Offset? _dragPos;
  bool _dragging = false;
  late final AnimationController _pulse;

  @override
  void initState() {
    super.initState();
    _pulse = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2200),
    )..repeat(reverse: true);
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
    final botMax = h - mq.padding.bottom - mq.viewInsets.bottom - _size - 20;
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
                      label: ar ? 'مساعد سجّل الذكي' : 'Sajjil Smart Assistant',
                      button: true,
                      child: AnimatedBuilder(
                        animation: _pulse,
                        builder: (_, child) {
                          final glow = 0.25 + (_pulse.value * 0.22);
                          final scale = _dragging ? 1.08 : (1.0 + _pulse.value * 0.035);
                          return Transform.scale(
                            scale: scale,
                            child: Container(
                              width: _size,
                              height: _size,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                gradient: const LinearGradient(
                                  begin: Alignment.topLeft,
                                  end: Alignment.bottomRight,
                                  colors: [
                                    Color(0xFF38BDF8),
                                    Color(0xFF2563EB),
                                    Color(0xFF10B981),
                                  ],
                                ),
                                border: Border.all(
                                  color: Colors.white.withValues(alpha: 0.72),
                                  width: 1.6,
                                ),
                                boxShadow: [
                                  BoxShadow(
                                    color: SajjilTheme.cobaltSky.withValues(alpha: glow),
                                    blurRadius: _dragging ? 20 : 14,
                                    spreadRadius: _dragging ? 2 : 1,
                                  ),
                                  const BoxShadow(
                                    color: Color(0x55000000),
                                    blurRadius: 10,
                                    offset: Offset(0, 4),
                                  ),
                                ],
                              ),
                              child: child,
                            ),
                          );
                        },
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            const Icon(
                              Icons.auto_awesome_rounded,
                              color: Colors.white,
                              size: 26,
                            ),
                            Positioned(
                              right: 8,
                              top: 8,
                              child: Container(
                                width: 8,
                                height: 8,
                                decoration: BoxDecoration(
                                  color: const Color(0xFF5EEAD4),
                                  shape: BoxShape.circle,
                                  border: Border.all(color: const Color(0xFF0F172A), width: 1.2),
                                ),
                              ),
                            ),
                          ],
                        ),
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
