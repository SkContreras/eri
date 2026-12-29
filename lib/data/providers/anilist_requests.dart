import 'package:dio/dio.dart';
import 'package:jiruhub/services/media/preview_diagnostics.dart';
import 'package:jiruhub/services/media/trailer_provider_backoff.dart';

class AniListRateLimited extends StateError {
  AniListRateLimited() : super('AniList rate limit');
}

/// Tracking, library sync and public metadata share the same endpoint.
/// Never replay a mutation on a timer. The sync queue owns pending changes.
class AniListRequests {
  AniListRequests({DateTime Function()? clock, TrailerProviderBackoff? limits})
    : _now = clock ?? DateTime.now,
      _limits = limits ?? TrailerProviderBackoff(clock: clock);

  static final shared = AniListRequests(limits: TrailerProviderBackoff.shared);
  static const _provider = PreviewDiagnosticProvider.anilist;
  final TrailerProviderBackoff _limits;
  final DateTime Function() _now;
  DateTime? _metadataUntil;

  DateTime? retryAt({bool metadata = false}) {
    final deadline = _limits.retryAt(_provider);
    final hold = _metadataUntil;
    if (metadata &&
        hold != null &&
        hold.isAfter(_now()) &&
        (deadline == null || hold.isAfter(deadline))) {
      return hold;
    }
    return deadline;
  }

  static bool limited(Object? body) {
    final errors = body is Map ? body['errors'] : null;
    if (errors is! List) return false;
    return errors.whereType<Map<Object?, Object?>>().any((e) {
      final message = e['message'].toString().toLowerCase();
      return e['status'].toString() == '429' ||
          message.contains('rate limit') ||
          message.contains('too many requests');
    });
  }

  void _observe(Response<dynamic> response, {required bool blocked}) {
    String? header(String key) => response.headers[key]?.firstOrNull;
    final left = int.tryParse(header('x-ratelimit-remaining') ?? '');
    if (!blocked && (left == null || left > 4)) return;
    final now = _now();
    final reset = int.tryParse(header('x-ratelimit-reset') ?? '');
    var after = header('retry-after');
    if (after == null && reset != null) {
      final seconds = reset - now.millisecondsSinceEpoch ~/ 1000;
      if (seconds > 0 && seconds <= 315360000) after = seconds.toString();
    }
    if (blocked || left == 0) {
      _limits.note429(_provider, after);
    } else {
      // Leave the last few requests for account data and user actions.
      final until = now.add(TrailerProviderBackoff.retryDelay(after, now));
      if (_metadataUntil == null || until.isAfter(_metadataUntil!)) {
        _metadataUntil = until;
      }
    }
  }

  Future<Response<dynamic>> request(
    Future<Response<dynamic>> Function() send, {
    bool metadata = false,
    bool allowPartial = false,
  }) async {
    if (retryAt(metadata: metadata) != null) throw AniListRateLimited();
    try {
      final response = await send();
      final blocked = response.statusCode == 429 || limited(response.data);
      _observe(response, blocked: blocked);
      if (blocked && (!allowPartial || response.statusCode == 429)) {
        throw AniListRateLimited();
      }
      return response;
    } on DioException catch (error) {
      final response = error.response;
      if (response == null ||
          error.type == DioExceptionType.cancel ||
          response.statusCode != 429 && !limited(response.data)) {
        rethrow;
      }
      _observe(response, blocked: true);
      throw AniListRateLimited();
    }
  }
}
