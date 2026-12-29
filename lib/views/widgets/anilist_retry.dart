import 'dart:async';

import 'package:flutter/material.dart';
import 'package:jiruhub/data/providers/anilist_requests.dart';
import 'package:jiruhub/utils/i18n.dart';

/// Only this small message needs to rebuild during a cooldown.
class AniListRetry extends StatefulWidget {
  const AniListRetry({
    super.key,
    required this.onRetry,
    this.metadata = false,
    this.message = 'anilist.load-error',
    this.action = 'common.retry',
    this.requests,
  });

  final VoidCallback? onRetry;
  final bool metadata;
  final String message, action;
  final AniListRequests? requests;

  @override
  State<AniListRetry> createState() => _AniListRetryState();
}

class _AniListRetryState extends State<AniListRetry> {
  Timer? _timer;

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final requests = widget.requests ?? AniListRequests.shared;
    final until = requests.retryAt(metadata: widget.metadata);
    _timer?.cancel();
    var message = widget.message.i18n;
    if (until != null) {
      final remaining = until.difference(DateTime.now()).inMilliseconds;
      final seconds = (remaining / 1000).ceil().clamp(1, 315360000);
      message = '${'anilist.rate-limited'.i18n} $seconds s';
      _timer = Timer(Duration(milliseconds: remaining.clamp(1, 1000)), () {
        if (mounted) setState(() {});
      });
    }
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 8,
      children: [
        Text(message, style: Theme.of(context).textTheme.bodySmall),
        TextButton(
          onPressed: until == null ? widget.onRetry : null,
          child: Text(widget.action.i18n),
        ),
      ],
    );
  }
}
