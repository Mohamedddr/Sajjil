import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_ble_peripheral/flutter_ble_peripheral.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:permission_handler/permission_handler.dart';

import '../core/security.dart';

/// Clean BLE wrapper supporting offline Student broadcasting & Professor scanning.
/// Gracefully disables BLE on desktop platforms (where Dynamic QR handles attendance).
class BleService {
  static final FlutterBlePeripheral _peripheral = FlutterBlePeripheral();
  static StreamSubscription<List<ScanResult>>? _scanSub;

  static bool get isMobile => Platform.isAndroid || Platform.isIOS;

  static Future<bool> requestPermissions() async {
    if (!isMobile) return false;
    final statuses = await <Permission>[
      Permission.bluetoothScan,
      Permission.bluetoothAdvertise,
      Permission.bluetoothConnect,
      if (Platform.isAndroid) Permission.locationWhenInUse,
    ].request();
    return statuses.values.every((s) => s.isGranted || s.isLimited);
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

  static Future<void> startStudentBroadcast({
    required String code,
    required String studentId,
    required String deviceId,
  }) async {
    if (!isMobile) {
      throw UnsupportedError('BLE broadcast requires Android or iOS');
    }
    final payload = SajjilSecurity.buildBleText(
      code: code,
      studentId: studentId,
      deviceId: deviceId,
    );
    final data = AdvertiseData(
      includeDeviceName: false,
      manufacturerId: SajjilSecurity.bleManufacturerId,
      manufacturerData: Uint8List.fromList(utf8.encode(payload)),
    );
    final settings = AdvertiseSettings(
      advertiseMode: AdvertiseMode.advertiseModeLowLatency,
      txPowerLevel: AdvertiseTxPower.advertiseTxPowerHigh,
      connectable: false,
      timeout: 0,
    );
    await _peripheral.start(advertiseData: data, advertiseSettings: settings);
  }

  static Future<void> stopStudentBroadcast() async {
    if (!isMobile) return;
    try {
      final isAdv = await _peripheral.isAdvertising;
      if (isAdv) await _peripheral.stop();
    } catch (_) {}
  }

  static Future<void> startProfessorScan({
    required void Function(String code, String studentId, String deviceTag, int rssi) onSignal,
  }) async {
    if (!isMobile) {
      throw UnsupportedError('BLE scan requires Android or iOS');
    }
    await stopProfessorScan();
    _scanSub = FlutterBluePlus.scanResults.listen((results) {
      for (final r in results) {
        final raw = r.advertisementData.manufacturerData[SajjilSecurity.bleManufacturerId];
        if (raw == null || raw.isEmpty) continue;
        try {
          final text = utf8.decode(raw, allowMalformed: true);
          final parsed = SajjilSecurity.parseBleText(text);
          if (parsed != null) {
            onSignal(parsed.code, parsed.studentId, parsed.deviceTag, r.rssi);
          }
        } catch (_) {}
      }
    });
    await FlutterBluePlus.startScan(
      androidScanMode: AndroidScanMode.lowLatency,
      continuousUpdates: true,
    );
  }

  static Future<void> stopProfessorScan() async {
    await _scanSub?.cancel();
    _scanSub = null;
    if (!isMobile) return;
    try {
      if (FlutterBluePlus.isScanningNow) {
        await FlutterBluePlus.stopScan();
      }
    } catch (_) {}
  }
}
