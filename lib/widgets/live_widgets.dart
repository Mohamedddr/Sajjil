import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:permission_handler/permission_handler.dart';

import '../core/i18n.dart';
import '../core/security.dart';
import '../core/theme.dart';
import '../services/ble_service.dart';

/// Animated concentric pulse radar ring that makes Sajjil feel truly ALIVE!
class LivePulseRadar extends StatefulWidget {
  final bool active;
  final Color color;
  final IconData icon;
  final double size;
  final String? badge;

  const LivePulseRadar({
    super.key,
    required this.active,
    this.color = SajjilTheme.emerald,
    required this.icon,
    this.size = 130,
    this.badge,
  });

  @override
  State<LivePulseRadar> createState() => _LivePulseRadarState();
}

class _LivePulseRadarState extends State<LivePulseRadar>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2100),
    );
    if (widget.active) _ctrl.repeat();
  }

  @override
  void didUpdateWidget(covariant LivePulseRadar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !_ctrl.isAnimating) {
      _ctrl.repeat();
    } else if (!widget.active && _ctrl.isAnimating) {
      _ctrl.stop();
      _ctrl.value = 0;
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.size;
    return SizedBox(
      width: s,
      height: s,
      child: Stack(
        alignment: Alignment.center,
        children: [
          if (widget.active)
            AnimatedBuilder(
              animation: _ctrl,
              builder: (_, __) => Stack(
                alignment: Alignment.center,
                children: [0.0, 0.33, 0.66].map((offset) {
                  final t = (_ctrl.value + offset) % 1.0;
                  return Container(
                    width: s * (0.45 + t * 0.55),
                    height: s * (0.45 + t * 0.55),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: widget.color.withValues(alpha: (1 - t) * 0.55),
                        width: 2.5,
                      ),
                      color: widget.color.withValues(alpha: (1 - t) * 0.10),
                    ),
                  );
                }).toList(),
              ),
            ),
          Container(
            width: s * 0.46,
            height: s * 0.46,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: widget.active ? widget.color : widget.color.withValues(alpha: 0.18),
              boxShadow: widget.active
                  ? [
                      BoxShadow(
                        color: widget.color.withValues(alpha: 0.45),
                        blurRadius: 22,
                        spreadRadius: 2,
                      ),
                    ]
                  : null,
            ),
            child: Icon(
              widget.icon,
              size: s * 0.24,
              color: widget.active ? Colors.white : widget.color,
            ),
          ),
          if (widget.badge != null && widget.badge!.isNotEmpty)
            Positioned(
              bottom: 6,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                decoration: BoxDecoration(
                  color: SajjilTheme.obsidian.withValues(alpha: 0.88),
                  borderRadius: BorderRadius.circular(99),
                  border: Border.all(color: widget.color.withValues(alpha: 0.7)),
                ),
                child: Text(
                  widget.badge!,
                  style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Colors.white),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Live Bluetooth & Camera readiness strip with ONE-TAP enable!
class HardwareStatusBar extends StatefulWidget {
  final bool showCamera;
  const HardwareStatusBar({super.key, this.showCamera = true});

  @override
  State<HardwareStatusBar> createState() => _HardwareStatusBarState();
}

class _HardwareStatusBarState extends State<HardwareStatusBar>
    with WidgetsBindingObserver {
  BluetoothAdapterState _btState = BluetoothAdapterState.unknown;
  bool _btPermOk = false;
  bool _camPermOk = false;
  StreamSubscription<BluetoothAdapterState>? _sub;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
    if (BleService.isMobile) {
      _sub = BleService.adapterStateStream.listen((s) {
        if (mounted) setState(() => _btState = s);
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _sub?.cancel();
    super.dispose();
  }

  Future<void> _refresh() async {
    if (!BleService.isMobile) return;
    final scanOk = await Permission.bluetoothScan.isGranted || await Permission.locationWhenInUse.isGranted;
    final camOk = await Permission.camera.isGranted;
    final btOn = await BleService.isBluetoothOn();
    if (mounted) {
      setState(() {
        _btPermOk = scanOk;
        _camPermOk = camOk;
        _btState = btOn ? BluetoothAdapterState.on : BluetoothAdapterState.off;
      });
    }
  }

  Future<void> _fixBluetooth() async {
    HapticFeedback.lightImpact();
    final res = await BleService.ensureBluetoothReady(autoTurnOn: true);
    await _refresh();
    if (!res.ok && mounted) {
      if (res.permanentlyDenied) {
        _showSettingsDialog(res.message);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(res.message)));
      }
    }
  }

  Future<void> _fixCamera() async {
    HapticFeedback.lightImpact();
    final res = await BleService.ensureCameraReady();
    await _refresh();
    if (!res.ok && mounted) {
      if (res.permanentlyDenied) {
        _showSettingsDialog(res.message);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(res.message)));
      }
    }
  }

  void _showSettingsDialog(String msg) {
    final ar = appLang.value == 'ar';
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ar ? 'مطلوب إذن من الإعدادات' : 'Permission required'),
        content: Text(msg),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('cancel'))),
          FilledButton(
            onPressed: () {
              Navigator.pop(ctx);
              BleService.openSettings();
            },
            child: Text(ar ? 'افتح الإعدادات' : 'Open Settings'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!BleService.isMobile) return const SizedBox.shrink();
    final ar = appLang.value == 'ar';
    final btReady = _btState == BluetoothAdapterState.on && _btPermOk;
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        _StatusChip(
          icon: btReady ? Icons.bluetooth_connected_rounded : Icons.bluetooth_disabled_rounded,
          label: btReady
              ? (ar ? 'البلوتوث جاهز' : 'Bluetooth Ready')
              : (_btState == BluetoothAdapterState.on
                  ? (ar ? 'اسمح بالبلوتوث' : 'Grant Bluetooth')
                  : (ar ? 'شغّل البلوتوث' : 'Turn On Bluetooth')),
          ok: btReady,
          onTap: _fixBluetooth,
        ),
        if (widget.showCamera)
          _StatusChip(
            icon: _camPermOk ? Icons.videocam_rounded : Icons.videocam_off_rounded,
            label: _camPermOk
                ? (ar ? 'الكاميرا جاهزة' : 'Camera Ready')
                : (ar ? 'فعّل الكاميرا' : 'Allow Camera'),
            ok: _camPermOk,
            onTap: _fixCamera,
          ),
      ],
    );
  }
}

class _StatusChip extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool ok;
  final VoidCallback onTap;

  const _StatusChip({
    required this.icon,
    required this.label,
    required this.ok,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final c = ok ? SajjilTheme.emerald : SajjilTheme.amber;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(99),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: c.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(99),
          border: Border.all(color: c.withValues(alpha: 0.55)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 16, color: c),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: c),
            ),
            if (!ok) ...[
              const SizedBox(width: 4),
              Icon(Icons.touch_app_rounded, size: 13, color: c),
            ],
          ],
        ),
      ),
    );
  }
}

/// Real working QR scanner page with runtime camera permission check,
/// torch toggle, camera flip, animated viewfinder, and friendly error UI!
class LiveQrScannerPage extends StatefulWidget {
  const LiveQrScannerPage({super.key});

  @override
  State<LiveQrScannerPage> createState() => _LiveQrScannerPageState();
}

class _LiveQrScannerPageState extends State<LiveQrScannerPage>
    with WidgetsBindingObserver {
  MobileScannerController? _controller;
  bool _checking = true;
  HardwareCheckResult? _permError;
  String? _camError;
  bool _handled = false;
  DateTime _lastInvalidMsg = DateTime.fromMillisecondsSinceEpoch(0);
  bool _torchOn = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initCamera();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final c = _controller;
    if (c == null) return;
    if (state == AppLifecycleState.resumed && !_handled) {
      c.start().catchError((_) {});
    } else if (state == AppLifecycleState.inactive || state == AppLifecycleState.paused) {
      c.stop().catchError((_) {});
    }
  }

  Future<void> _initCamera() async {
    setState(() {
      _checking = true;
      _permError = null;
      _camError = null;
    });
    final res = await BleService.ensureCameraReady();
    if (!mounted) return;
    if (!res.ok) {
      setState(() {
        _checking = false;
        _permError = res;
      });
      return;
    }
    await _controller?.dispose();
    // Let Android close the runtime permission dialog completely before binding CameraX!
    await Future.delayed(const Duration(milliseconds: 220));
    if (!mounted) return;

    final ctrl = MobileScannerController(
      autoStart: false,
      detectionSpeed: DetectionSpeed.normal,
      facing: CameraFacing.back,
      returnImage: false,
      formats: const [BarcodeFormat.qrCode],
    );
    setState(() {
      _controller = ctrl;
      _checking = false;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {
        await ctrl.start();
      } catch (e) {
        if (mounted) setState(() => _camError = '$e');
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ar = appLang.value == 'ar';
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(tr('scan_qr')),
        actions: [
          if (_controller != null) ...[
            IconButton(
              icon: Icon(_torchOn ? Icons.flash_on_rounded : Icons.flash_off_rounded),
              onPressed: () async {
                await _controller?.toggleTorch();
                if (mounted) setState(() => _torchOn = !_torchOn);
              },
            ),
            IconButton(
              icon: const Icon(Icons.cameraswitch_rounded),
              onPressed: () => _controller?.switchCamera(),
            ),
          ],
        ],
      ),
      body: _checking
          ? const Center(child: CircularProgressIndicator(color: SajjilTheme.emerald))
          : _permError != null
              ? _buildPermissionError(ar)
              : _camError != null
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.videocam_off_rounded, size: 64, color: SajjilTheme.crimson),
                            const SizedBox(height: 12),
                            Text(
                              ar ? 'تعذّر تشغيل الكاميرا — اضغط إعادة المحاولة أو اسمح من الإعدادات.\n$_camError' : 'Camera start error:\n$_camError',
                              textAlign: TextAlign.center,
                              style: const TextStyle(color: Colors.white),
                            ),
                            const SizedBox(height: 16),
                            Wrap(
                              spacing: 10,
                              children: [
                                FilledButton.icon(onPressed: _initCamera, icon: const Icon(Icons.refresh_rounded), label: Text(ar ? 'إعادة المحاولة' : 'Retry')),
                                OutlinedButton.icon(onPressed: BleService.openSettings, icon: const Icon(Icons.settings_rounded), label: Text(ar ? 'الإعدادات' : 'Settings')),
                              ],
                            ),
                          ],
                        ),
                      ),
                    )
                  : Stack(
                  fit: StackFit.expand,
                  children: [
                    MobileScanner(
                      controller: _controller,
                      onDetect: (capture) {
                        if (_handled) return;
                        for (final code in capture.barcodes) {
                          final raw = code.rawValue;
                          if (raw == null || raw.isEmpty) continue;
                          final parsed = SajjilSecurity.parseQrPayload(raw);
                          if (parsed != null) {
                            _handled = true;
                            HapticFeedback.mediumImpact();
                            Navigator.of(context).pop(parsed);
                            return;
                          }
                        }
                        if (DateTime.now().difference(_lastInvalidMsg).inSeconds >= 3) {
                          _lastInvalidMsg = DateTime.now();
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(tr('qr_invalid')),
                              duration: const Duration(seconds: 2),
                            ),
                          );
                        }
                      },
                      errorBuilder: (_, error, __) => Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.videocam_off_rounded, size: 64, color: SajjilTheme.crimson),
                              const SizedBox(height: 12),
                              Text(
                                ar
                                    ? 'مقدرناش نشغّل الكاميرا (${error.errorCode.name}). جرّب تاني أو راجع إذن الكاميرا.'
                                    : 'Camera failed to start (${error.errorCode.name}). Check permission and retry.',
                                textAlign: TextAlign.center,
                                style: const TextStyle(color: Colors.white),
                              ),
                              const SizedBox(height: 16),
                              FilledButton.icon(
                                onPressed: _initCamera,
                                icon: const Icon(Icons.refresh_rounded),
                                label: Text(ar ? 'إعادة المحاولة' : 'Retry'),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    // Crisp viewfinder frame
                    Center(
                      child: Container(
                        width: 245,
                        height: 245,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(24),
                          border: Border.all(color: SajjilTheme.mint, width: 3.5),
                          boxShadow: [
                            BoxShadow(
                              color: SajjilTheme.cobalt.withValues(alpha: 0.30),
                              blurRadius: 22,
                            ),
                          ],
                        ),
                      ),
                    ),
                    Positioned(
                      bottom: 44,
                      left: 24,
                      right: 24,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.7),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Text(
                          ar
                              ? 'وجّه الكاميرا على كود QR المعروض عند الدكتور (بيتغير كل 10 ثواني)'
                              : 'Point the camera at the professor’s rotating QR code',
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
                        ),
                      ),
                    ),
                  ],
                ),
    );
  }

  Widget _buildPermissionError(bool ar) {
    final err = _permError!;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircleAvatar(
              radius: 36,
              backgroundColor: Color(0x33F59E0B),
              child: Icon(Icons.videocam_off_rounded, size: 38, color: SajjilTheme.amber),
            ),
            const SizedBox(height: 16),
            Text(
              err.message,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 20),
            FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: SajjilTheme.emeraldDark, foregroundColor: Colors.white),
              onPressed: () async {
                if (err.permanentlyDenied) {
                  await BleService.openSettings();
                } else {
                  await _initCamera();
                }
              },
              icon: Icon(err.permanentlyDenied ? Icons.settings_rounded : Icons.videocam_rounded),
              label: Text(
                err.permanentlyDenied
                    ? (ar ? 'افتح إعدادات التطبيق' : 'Open App Settings')
                    : (ar ? 'اسمح بالكاميرا' : 'Allow Camera'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
