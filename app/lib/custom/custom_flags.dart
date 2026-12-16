/// Compile-time feature flags for the custom lite build.
///
/// Every flag is a compile-time `const`, so Dart AOT whole-program analysis
/// (`flutter build apk --release`) tree-shakes unreachable widgets, state
/// providers, and l10n getters out of `libapp.so`.
///
/// To re-enable any feature for a single build, pass e.g.
/// `--dart-define=DSH_ENABLE_BOTS=true`.
abstract final class CustomFlags {
  /// DS Bot pages, drawer entry, inbox polling, and session filters.
  static const bool enableBots = bool.fromEnvironment(
    'DSH_ENABLE_BOTS',
    defaultValue: false,
  );

  /// 3D Whale Island ("鲸屿") preview cards, stage sheet, and registry claim.
  static const bool enableWhaleIsland = bool.fromEnvironment(
    'DSH_ENABLE_WHALE_ISLAND',
    defaultValue: false,
  );

  /// Cross-device companion social features (门廊, 串门, 盲信箱, 海洋脉冲, 邀请链接).
  static const bool enableCompanionSocial = bool.fromEnvironment(
    'DSH_ENABLE_COMPANION_SOCIAL',
    defaultValue: false,
  );
}
