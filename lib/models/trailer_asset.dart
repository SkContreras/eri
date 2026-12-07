enum TrailerSource { youtube, directVideo }

class TrailerAsset {
  const TrailerAsset._(this.source, this.reference);
  final TrailerSource source;
  final String reference;

  static TrailerAsset? youtube(String? id) =>
    id != null && RegExp(r'^[A-Za-z0-9_-]{11}$').hasMatch(id)
      ? TrailerAsset._(TrailerSource.youtube, id) : null;

  /// Caller must supply an authorized direct media URL, never an extracted embed.
  static TrailerAsset? direct(String? url) {
    final uri = Uri.tryParse(url ?? '');
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) return null;
    final host = uri.host.toLowerCase();
    if (host == 'youtube.com' || host.endsWith('.youtube.com') ||
        host == 'youtu.be' || host.endsWith('.googlevideo.com') ||
        host == 'googlevideo.com' || host == 'youtube-nocookie.com' ||
        host.endsWith('.youtube-nocookie.com')) return null;
    return TrailerAsset._(TrailerSource.directVideo, uri.toString());
  }
}
