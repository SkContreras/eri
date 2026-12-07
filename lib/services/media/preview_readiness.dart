/// Readiness is independent of the existence of a rendering controller.
class PreviewReadiness {
  bool loaded = false;
  bool playRequested = false;
  bool confirmed = false;

  bool update({required bool playing, required int? width, required int? height}) {
    if (!loaded || !playRequested || !playing ||
        (width ?? 0) <= 0 || (height ?? 0) <= 0) return false;
    confirmed = true;
    return true;
  }

  void reset() {
    loaded = false;
    playRequested = false;
    confirmed = false;
  }
}
