import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_ble_peripheral/flutter_ble_peripheral.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:permission_handler/permission_handler.dart';

import '../core/i18n.dart';
import '../core/security.dart';
import '../core/signal_v2.dart';

enum BlePowerLevel { high, medium, low, veryLow }

class HardwareCheckResult {
  final bool ok;
  final bool permanentlyDenied;
  final bool bluetoothOff;
  final String message;

  const HardwareCheckResult({
    required this.ok,
    this.permanentlyDenied = false,
    this.bluetoothOff = false,
    this.message = '',
  });
}

/// Hybrid BLE & hardware service:
///   - Real runtime permissions (Android 12+ SCAN/ADVERTISE/CONNECT + <=11 Location + Camera)
///   - Native Android "Turn on Bluetooth?" dialog (`FlutterBluePlus.turnOn()`)
///   - Isolated Sajjil packet decoding: `0x534A` SA/SB + `SigV2` 128-bit CRC8 UUID (`SJ`)
///   - Live `isAdvertising` check & `isLocationServiceOff` warning
///   - 4-level TX power (`high` / `medium` / `low` / `veryLow`)
class BleService {
  static final FlutterBlePeripheral _peripheral = FlutterBlePeripheral();
  static StreamSubscription<List<ScanResult>>? _scanSub;

  /// Controlled from Settings ("استقبال إشارات الآيفون - تجريبي")
  static bool sigV2Enabled = true;

  static bool get isMobile => Platform.isAndroid || Platform.isIOS;

  static Stream<BluetoothAdapterState> get adapterStateStream {
    if (!isMobile) return const Stream.empty();
    return FlutterBluePlus.adapterState;
  }

  static AdvertiseTxPower _mapTx(BlePowerLevel level) {
    switch (level) {
      case BlePowerLevel.high:
        return AdvertiseTxPower.advertiseTxPowerHigh;
      case BlePowerLevel.medium:
        return AdvertiseTxPower.advertiseTxPowerMedium;
      case BlePowerLevel.low:
        return AdvertiseTxPower.advertiseTxPowerLow;
      case BlePowerLevel.veryLow:
        return AdvertiseTxPower.advertiseTxPowerUltraLow;
    }
  }

  static Future<bool> isAdvertising() async {
    if (!isMobile) return false;
    try {
      return await _peripheral.isAdvertising;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> isLocationServiceOff() async {
    if (!Platform.isAndroid) return false;
    try {
      return (await Permission.location.serviceStatus) == ServiceStatus.disabled;
    } catch (_) {
      return false;
    }
  }

  static Future<HardwareCheckResult> requestBluetoothPermissions() async {
    if (!isMobile) {
      return HardwareCheckResult(
        ok: false,
        message: appLang.value == 'ar' ? 'البلوتوث متاح على أندرويد وآيفون فقط.' : 'Bluetooth requires Android or iOS.',
      );
    }

    if (Platform.isAndroid) {
      final bleStatuses = await <Permission>[
        Permission.bluetoothScan,
        Permission.bluetoothAdvertise,
        Permission.bluetoothConnect,
      ].request();

      final anyPermDenied = bleStatuses.values.any((s) => s.isPermanentlyDenied);
      final bleGranted = bleStatuses.values.every((s) => s.isGranted || s.isLimited);

      if (!bleGranted) {
        final loc = await Permission.locationWhenInUse.request();
        final scanDenied = bleStatuses[Permission.bluetoothScan]?.isDenied ?? false;
        if (loc.isGranted && !scanDenied) {
          return const HardwareCheckResult(ok: true);
        }
        return HardwareCheckResult(
          ok: false,
          permanentlyDenied: anyPermDenied || loc.isPermanentlyDenied,
          message: appLang.value == 'ar'
              ? 'اسمح بإذن البلوتوث (الأجهزة القريبة) عشان التطبيق يلقط الإشارة.'
              : 'Allow Nearby Devices / Bluetooth permission to use live attendance.',
        );
      }
      return const HardwareCheckResult(ok: true);
    }

    final bt = await Permission.bluetooth.request();
    if (bt.isGranted || bt.isLimited) return const HardwareCheckResult(ok: true);
    return HardwareCheckResult(
      ok: false,
      permanentlyDenied: bt.isPermanentlyDenied,
      message: appLang.value == 'ar' ? 'اسمح بإذن البلوتوث من الإعدادات.' : 'Allow Bluetooth permission in Settings.',
    );
  }

  static Future<bool> isBluetoothOn() async {
    if (!isMobile) return false;
    try {
      final state = await FlutterBluePlus.adapterState
          .where((s) => s != BluetoothAdapterState.unknown)
          .first
          .timeout(const Duration(seconds: 3), onTimeout: () => BluetoothAdapterState.unknown);
      return state == BluetoothAdapterState.on;
    } catch (_) {
      return false;
    }
  }

  static Future<HardwareCheckResult> ensureBluetoothReady({bool autoTurnOn = true}) async {
    final perm = await requestBluetoothPermissions();
    if (!perm.ok) return perm;

    if (await isBluetoothOn()) return const HardwareCheckResult(ok: true);

    if (autoTurnOn && Platform.isAndroid) {
      try {
        await FlutterBluePlus.turnOn();
        if (await isBluetoothOn()) return const HardwareCheckResult(ok: true);
      } catch (_) {}
    }

    return HardwareCheckResult(
      ok: false,
      bluetoothOff: true,
      message: appLang.value == 'ar' ? 'البلوتوث مقفول — اضغط تشغيل عشان نبدأ.' : 'Bluetooth is off — tap to turn it on.',
    );
  }

  static Future<HardwareCheckResult> ensureCameraReady() async {
    if (!isMobile) {
      return HardwareCheckResult(
        ok: false,
        message: appLang.value == 'ar' ? 'الكاميرا متاحة على الموبايل فقط.' : 'Camera is available on mobile only.',
      );
    }
    var status = await Permission.camera.status;
    if (!status.isGranted && !status.isLimited) {
      status = await Permission.camera.request();
    }
    if (status.isGranted || status.isLimited) return const HardwareCheckResult(ok: true);
    return HardwareCheckResult(
      ok: false,
      permanentlyDenied: status.isPermanentlyDenied,
      message: appLang.value == 'ar'
          ? 'اسمح بإذن الكاميرا عشان تمسح كود QR.'
          : 'Allow Camera permission to scan the QR code.',
    );
  }

  static Future<bool> openSettings() => openAppSettings();

  /// Method 1 (AT): Student broadcasts `SA<studentId><code4>` on Android (`0x534A`),
  /// or `SigV2` 128-bit `SJ` UUID on iOS!
  static Future<void> startStudentBroadcast({
    required String code,
    required String studentId,
    required String deviceId,
    BlePowerLevel power = BlePowerLevel.high,
  }) async {
    if (!isMobile) throw UnsupportedError('BLE broadcast requires Android or iOS');
    await stopBroadcast();
    await Future.delayed(const Duration(milliseconds: 120));

    final data = Platform.isIOS
        ? AdvertiseData(
            serviceUuid: SignalV2.bytesToUuid(SignalV2.encodeSigV2Student(studentId, code)),
            includeDeviceName: false,
          )
        : AdvertiseData(
            manufacturerId: SignalV2.manufacturerId,
            manufacturerData: Uint8List.fromList(
              utf8.encode(SignalV2.buildAtText(studentId: studentId, code4: code)),
            ),
            includeDeviceName: false,
          );

    await _peripheral.start(
      advertiseData: data,
      advertiseSettings: AdvertiseSettings(
        advertiseMode: AdvertiseMode.advertiseModeBalanced,
        txPowerLevel: _mapTx(power),
        connectable: false,
        timeout: 0,
      ),
    );
  }

  /// Method 2 (BR): Doctor (hop=0) or Student relay (hop+1) broadcasts rotating 12s token
  /// with embedded `accIndex` (so students know the exact proof window even offline!).
  static Future<void> startBrBroadcast({
    required String code,
    required int hop,
    required int accIndex,
    required String tokenHex8,
    BlePowerLevel power = BlePowerLevel.high,
  }) async {
    if (!isMobile) throw UnsupportedError('BLE broadcast requires Android or iOS');
    await stopBroadcast();
    await Future.delayed(const Duration(milliseconds: 120));

    final data = Platform.isIOS
        ? AdvertiseData(
            serviceUuid: SignalV2.bytesToUuid(
              SignalV2.encodeSigV2Doctor(code, hop, accIndex, tokenHex8),
            ),
            includeDeviceName: false,
          )
        : AdvertiseData(
            manufacturerId: SignalV2.manufacturerId,
            manufacturerData: Uint8List.fromList(
              utf8.encode(
                SignalV2.buildBrText(
                  code5: code,
                  hop: hop,
                  accIndex: accIndex,
                  tokenHex8: tokenHex8,
                ),
              ),
            ),
            includeDeviceName: false,
          );

    await _peripheral.start(
      advertiseData: data,
      advertiseSettings: AdvertiseSettings(
        advertiseMode: AdvertiseMode.advertiseModeLowLatency,
        txPowerLevel: _mapTx(power),
        connectable: false,
        timeout: 0,
      ),
    );
  }

  static Future<void> stopBroadcast() async {
    if (!isMobile) return;
    try {
      await _peripheral.stop();
    } catch (_) {}
  }

  /// Professor scans for isolated Sajjil student signals:
  ///   1. Sajjil `0x534A` ("SA<id><code4>") + legacy SJ text format
  ///   2. iOS `SigV2` 128-bit `SJ` UUID (CRC8 verified)
  static Future<void> startProfessorScan({
    required void Function(String code, String studentId, String deviceTag, String remoteId, DateTime ts, int rssi) onSignal,
  }) async {
    if (!isMobile) throw UnsupportedError('BLE scan requires Android or iOS');
    await stopScan();
    _scanSub = FlutterBluePlus.scanResults.listen((results) {
      for (final r in results) {
        final rid = r.device.remoteId.str;
        final ts = r.timeStamp;

        // 1. Sajjil-isolated 0x534A SA/legacy packet (NEVER picks up Mawgood 0xFFFF!)
        final mfg = r.advertisementData.manufacturerData[SignalV2.manufacturerId];
        if (mfg != null && mfg.isNotEmpty) {
          final txt = utf8.decode(mfg, allowMalformed: true);
          final parsed = SignalV2.parseAtText(txt);
          if (parsed != null) {
            final tag = SajjilSecurity.shortDeviceTag(rid);
            onSignal(parsed.code, parsed.studentId, tag, rid, ts, r.rssi);
            continue;
          }
          if (mfg[0] != 0xB2) {
            final legacy = SajjilSecurity.parseBleText(txt);
            if (legacy != null) {
              onSignal(legacy.code, legacy.studentId, legacy.deviceTag, rid, ts, r.rssi);
              continue;
            }
          }
        }

        // 3. iOS SigV2 UUID packet
        if (sigV2Enabled && r.advertisementData.serviceUuids.isNotEmpty) {
          final v2 = SignalV2.decodeSigV2FromUuids(
            r.advertisementData.serviceUuids.map((g) => g.toString()).toList(),
          );
          if (v2 != null && v2.isStudent) {
            final tag = SajjilSecurity.shortDeviceTag(rid);
            onSignal(v2.code, v2.studentId, tag, rid, ts, r.rssi);
          }
        }
      }
    });
    await restartRawScan();
  }

  /// Student scans for Doctor's rotating SB packets (`0x534A` OR iOS `SigV2` `SJ` UUID!).
  static Future<void> startStudentBrScan({
    String? targetCode,
    required void Function(String code, int hop, int accIndex, String tokenHex8, int rssi) onBrSignal,
  }) async {
    if (!isMobile) throw UnsupportedError('BLE scan requires Android or iOS');
    await stopScan();
    _scanSub = FlutterBluePlus.scanResults.listen((results) {
      for (final r in results) {
        SigV2Packet? pkt;
        final mfg = r.advertisementData.manufacturerData[SignalV2.manufacturerId];
        if (mfg != null && mfg.length == 17) {
          pkt = SignalV2.parseBrText(String.fromCharCodes(mfg));
        } else if (sigV2Enabled && r.advertisementData.serviceUuids.isNotEmpty) {
          final v2 = SignalV2.decodeSigV2FromUuids(
            r.advertisementData.serviceUuids.map((g) => g.toString()).toList(),
          );
          if (v2 != null && !v2.isStudent) pkt = v2;
        }
        if (pkt == null) continue;
        if (targetCode != null && targetCode.isNotEmpty && pkt.code != targetCode) continue;
        onBrSignal(pkt.code, pkt.hop, pkt.accIndex, pkt.tokenHex8, r.rssi);
      }
    });
    await restartRawScan();
  }

  /// Restarts the underlying BLE scan (used by the 20s / 8s stale watchdog!).
  static Future<void> restartRawScan() async {
    if (!isMobile) return;
    try {
      await FlutterBluePlus.stopScan();
    } catch (_) {}
    await FlutterBluePlus.startScan(
      withMsd: sigV2Enabled ? <MsdFilter>[] : [MsdFilter(SignalV2.manufacturerId)],
      androidScanMode: AndroidScanMode.lowLatency,
      continuousUpdates: true,
    );
  }

  static Future<void> stopScan() async {
    await _scanSub?.cancel();
    _scanSub = null;
    if (!isMobile) return;
    try {
      await FlutterBluePlus.stopScan();
    } catch (_) {}
  }
}
