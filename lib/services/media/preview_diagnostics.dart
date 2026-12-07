import 'dart:convert';
import 'package:jiruhub/models/trailer_asset.dart';
import 'package:jiruhub/models/trailer_error.dart';
import 'package:jiruhub/models/featured_media_state.dart';
import 'package:jiruhub/utils/log.dart';

enum PreviewDiagnosticEvent {
  selection, stateChanged, initializing, ready, playbackStarted, durationLimit,
  failure, staticArtwork, released, releaseFailed, circuitBlocked,
  alternative, providerQuery, providerLimited, providerFailed,
}
enum PreviewDiagnosticProvider { anilist, tmdb, jikan }

/// No arbitrary strings, exceptions, stack traces, URLs, IDs, request bodies
/// or credentials are accepted. Existing log sink retains its opt-in policy.
class PreviewDiagnostics {
  static Map<String, Object> fields(PreviewDiagnosticEvent event, {
    int? generation, TrailerSource? source, FeaturedMediaState? state,
    TrailerError? error, PreviewDiagnosticProvider? provider,
  }) => {
    'event': event.name,
    if (generation != null) 'generation': generation,
    if (source != null) 'source': source.name,
    if (state != null) 'state': state.name,
    if (provider != null) 'provider': provider.name,
    if (error != null) 'reason': error.reason.name,
    if (error != null && error.code is int && const {2,5,100,101,150,153,429}.contains(error.code))
      'code': error.code as int,
  };

  static void record(PreviewDiagnosticEvent event, {
    int? generation, TrailerSource? source, FeaturedMediaState? state,
    TrailerError? error, PreviewDiagnosticProvider? provider,
  }) {
    final message = '[Preview] ${jsonEncode(fields(event, generation:generation,
      source:source, state:state, error:error, provider:provider))}';
    if (error != null || event == PreviewDiagnosticEvent.releaseFailed) {
      logger.warning(message);
    } else {
      logger.info(message);
    }
  }
}
