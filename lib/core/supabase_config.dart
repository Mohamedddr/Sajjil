import 'runtime_guard.dart';

/// Client configuration for Sajjil backend services.
/// Sensitive identifiers are shielded at rest so static string dumps do not
/// expose endpoints or project details in clear text.
class SajjilSupabaseConfig {
  static const List<int> _u = [
    255, 70, 172, 179, 194, 83, 210, 173, 214, 156, 59, 194, 81, 72, 119, 125,
    172, 163, 42, 1, 64, 214, 109, 44, 67, 242, 105, 152, 108, 221, 196, 19,
    178, 241, 7, 174, 117, 246, 179, 170,
  ];
  static const List<int> _k = [
    197, 148, 82, 82, 81, 55, 46, 61, 4, 131, 226, 0, 95, 78, 116, 54, 178,
    161, 88, 198, 255, 13, 132, 218, 211, 208, 197, 175, 212, 78, 176, 136,
    104, 78, 134, 5, 196, 219, 240, 104, 22, 68, 39, 66, 26, 24,
  ];
  static const List<int> _g = [
    22, 25, 56, 138, 237, 228, 7, 110, 89, 139, 130, 229, 228, 127, 164, 18,
    147, 72, 245, 22, 173, 84, 18, 251, 96, 215, 134, 109, 161, 144, 97, 192,
    47, 86, 95, 83, 106, 235, 232, 69, 100, 76, 107, 26, 193, 194, 215, 133,
    172, 203, 8, 153, 176, 143, 37, 36, 67, 58, 33, 200, 158, 45, 36, 243, 10,
    249, 136, 134, 63, 108, 227, 170,
  ];

  static String get url => RuntimeGuard.unseal(_u, 0x3D);
  static String get publishableKey => RuntimeGuard.unseal(_k, 0x71);
  static String get googleWebClientId => RuntimeGuard.unseal(_g, 0x9B);
}
