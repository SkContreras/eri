import 'home_performance_profile.dart';

/// A zero saved duration means the selected profile's default.
class HomeMediaPreferences {
  const HomeMediaPreferences({required this.autoplay, required this.youtube,
    required this.profile, required this.seconds, this.fullPreview = false});
  final bool autoplay, youtube;
  final HomePerformanceProfile profile;
  final int seconds;
  final bool fullPreview;

  static const durations = [0, 10, 15, 20, 30];
  static int parseSeconds(Object? raw) => raw is int && durations.contains(raw) ? raw : 0;
  static Duration effectiveLimit(HomePerformanceProfile profile, int seconds) {
    final cap = profile.previewLimit;
    final value = Duration(seconds: parseSeconds(seconds));
    return value == Duration.zero || value > cap ? cap : value;
  }
  Duration get limit => effectiveLimit(profile, seconds);
  bool get automatic => autoplay && profile.autoplay;
}
