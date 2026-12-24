import 'dart:convert';

import 'package:flutter/material.dart';

import '../core/i18n.dart';
import '../core/theme.dart';
import '../data/local_db.dart';
import '../features/shared/support_page.dart';
import 'supabase_service.dart';

/// Offline-cached entitlement engine for Sajjil:
///   - Core attendance (`live`) stays **FREE FOREVER** and never locks!
///   - Honors `overrides > features` from `get_my_entitlements()`.
///   - Supports Founding 50 Doctors (6 months Pro free!).
class EntitlementSnapshot {
  final bool signedIn;
  final String role;
  final String plan; // 'free' | 'pro' | 'institution'
  final String status;
  final String freeUntil;
  final int graceDays;
  final bool locked;
  final String lockNote;
  final bool isProActive;
  final bool isAiProActive;
  final bool promoEnabled;
  final int promoMaxDoctors;
  final int promoMonths;
  final int promoUsedDoctors;
  final int promoRemaining;
  final String promoLabel;
  final Map<String, String> overrides;
  final Map<String, String> features;

  const EntitlementSnapshot({
    this.signedIn = false,
    this.role = 'doctor',
    this.plan = 'free',
    this.status = 'active',
    this.freeUntil = '',
    this.graceDays = 7,
    this.locked = false,
    this.lockNote = '',
    this.isProActive = false,
    this.isAiProActive = false,
    this.promoEnabled = false,
    this.promoMaxDoctors = 0,
    this.promoMonths = 0,
    this.promoUsedDoctors = 0,
    this.promoRemaining = 0,
    this.promoLabel = '',
    this.overrides = const {},
    this.features = const {'live': 'free', 'grades': 'free', 'alerts': 'free', 'ai': 'pro'},
  });

  factory EntitlementSnapshot.fromJson(Map<String, dynamic> m) {
    Map<String, String> toStrMap(dynamic raw) {
      if (raw is! Map) return {};
      return raw.map((k, v) => MapEntry('$k', '$v'));
    }

    final promo = m['promo'] is Map ? Map<String, dynamic>.from(m['promo'] as Map) : <String, dynamic>{};

    return EntitlementSnapshot(
      signedIn: m['signed_in'] == true,
      role: '${m['role'] ?? 'doctor'}',
      plan: '${m['plan'] ?? 'free'}',
      status: '${m['status'] ?? 'active'}',
      freeUntil: '${m['free_until'] ?? ''}',
      graceDays: (m['grace_days'] is num) ? (m['grace_days'] as num).toInt() : 7,
      locked: m['locked'] == true,
      lockNote: '${m['lock_note'] ?? ''}',
      isProActive: m['is_pro_active'] == true,
      isAiProActive: m['is_ai_pro_active'] == true,
      promoEnabled: promo['enabled'] == true,
      promoMaxDoctors: (promo['max_doctors'] is num) ? (promo['max_doctors'] as num).toInt() : 0,
      promoMonths: (promo['months'] is num) ? (promo['months'] as num).toInt() : 0,
      promoUsedDoctors: (promo['used_doctors'] is num) ? (promo['used_doctors'] as num).toInt() : 0,
      promoRemaining: (promo['remaining'] is num) ? (promo['remaining'] as num).toInt() : 0,
      promoLabel: '${promo['label'] ?? ''}',
      overrides: toStrMap(m['overrides']),
      features: toStrMap(m['features']),
    );
  }

  Map<String, dynamic> toJson() => {
        'signed_in': signedIn,
        'role': role,
        'plan': plan,
        'status': status,
        'free_until': freeUntil,
        'grace_days': graceDays,
        'locked': locked,
        'lock_note': lockNote,
        'is_pro_active': isProActive,
        'is_ai_pro_active': isAiProActive,
        'promo': {
          'enabled': promoEnabled,
          'max_doctors': promoMaxDoctors,
          'months': promoMonths,
          'used_doctors': promoUsedDoctors,
          'remaining': promoRemaining,
          'label': promoLabel,
        },
        'overrides': overrides,
        'features': features,
      };
}

class EntitlementService {
  static const _kvKey = 'cached_entitlements_v1';
  static EntitlementSnapshot _cached = const EntitlementSnapshot();

  static EntitlementSnapshot get current => _cached;

  /// Loads cached snapshot immediately from SQLite, then refreshes from Supabase when online.
  static Future<EntitlementSnapshot> load({bool forceRefresh = false}) async {
    try {
      final raw = await LocalDb.getKv(_kvKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          _cached = EntitlementSnapshot.fromJson(Map<String, dynamic>.from(decoded));
        }
      }
    } catch (_) {}

    if (forceRefresh || SupabaseService.isSignedIn) {
      final remote = await SupabaseService.fetchMyEntitlements();
      if (remote != null) {
        _cached = EntitlementSnapshot.fromJson(remote);
        await LocalDb.setKv(_kvKey, jsonEncode(_cached.toJson()));
      }
    }
    return _cached;
  }

  /// Resolves access policy (`free` / `pro` / `off`):
  ///   1. Core attendance (`live`) is ALWAYS free and unlocked.
  ///   2. Doctor-specific `overrides[featureKey]` wins over global `features[featureKey]`.
  static String featureGate(String featureKey) {
    if (featureKey == 'live') return 'free';
    return _cached.overrides[featureKey] ?? _cached.features[featureKey] ?? 'free';
  }

  static bool canUse(String featureKey) {
    if (featureKey == 'live') return true;
    final gate = featureGate(featureKey);
    if (gate == 'off') return false;
    if (gate == 'free') return true;
    if (gate == 'ai_pro') return _cached.isAiProActive;
    return _cached.isProActive;
  }

  /// Clean, non-pushy Pro upgrade sheet highlighting the Founding 50 Doctors offer.
  static Future<void> showProUpgradeSheet(
    BuildContext context, {
    required String featureName,
    String featureKey = 'ai',
  }) async {
    final ar = appLang.value == 'ar';
    final gate = featureGate(featureKey);
    final isOff = gate == 'off';
    final promoActive = _cached.promoEnabled && _cached.promoRemaining > 0 && _cached.promoMonths > 0;

    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: (isOff ? SajjilTheme.amber : SajjilTheme.cobalt).withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Icon(
                      isOff ? Icons.pause_circle_outline_rounded : Icons.workspace_premium_rounded,
                      color: isOff ? SajjilTheme.amber : SajjilTheme.cobaltSky,
                      size: 26,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          isOff
                              ? (ar ? 'الميزة متوقفة مؤقتًا' : 'Feature temporarily paused')
                              : (ar ? 'ميزة سجّل Pro' : 'Sajjil Pro Feature'),
                          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900),
                        ),
                        Text(
                          featureName,
                          style: TextStyle(fontSize: 13, color: Theme.of(context).colorScheme.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: SajjilTheme.emerald.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: SajjilTheme.emerald.withValues(alpha: 0.4)),
                ),
                child: Text(
                  isOff
                      ? (ar
                          ? 'تحضير الطلاب الأساسي (SB / QR / SA) شغّال ومجاني دائمًا.'
                          : 'Core attendance remains free and active forever.')
                      : (ar
                          ? (promoActive
                              ? '${_cached.promoLabel.isNotEmpty ? _cached.promoLabel : "عرض الإطلاق"}: ${_cached.promoMonths} شهور Pro مجانًا!\n'
                                  'متبقي ${_cached.promoRemaining} مكان متاح حاليًا.\n\n'
                                  'ملحوظة: التحضير الأساسي وتقارير الغياب مجانية مدى الحياة.'
                              : 'الميزة دي ضمن باقة سجّل Pro.\n'
                                  'تواصل مع الدعم لتفعيل اشتراكك بسهولة.\n\n'
                                  'ملحوظة: التحضير الأساسي وتقارير الغياب مجانية مدى الحياة.')
                          : (promoActive
                              ? 'Launch offer: ${_cached.promoMonths} months Pro free (${_cached.promoRemaining} spots left).\n'
                                  'Core attendance always stays free forever.'
                              : 'This feature is part of Sajjil Pro. Contact support to activate.\n'
                                  'Core attendance always stays free forever.')),
                  style: const TextStyle(fontSize: 13, height: 1.5, fontWeight: FontWeight.w600),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.pop(ctx),
                      child: Text(ar ? 'تمام' : 'Close'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(backgroundColor: SajjilTheme.emeraldDark, foregroundColor: Colors.white),
                      onPressed: () {
                        Navigator.pop(ctx);
                        Navigator.of(context).push(
                          MaterialPageRoute(builder: (_) => const SupportPage(role: 'doctor')),
                        );
                      },
                      icon: const Icon(Icons.support_agent_rounded, size: 18),
                      label: Text(ar ? 'تواصل للتفعيل' : 'Contact Support'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
