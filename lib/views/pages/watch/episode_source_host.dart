import 'package:flutter/material.dart';
import 'package:jiruhub/services/media/episode_sources.dart';

/// Keep the same route while switching sources, including its back target.
/// Unmount the previous player before waiting for the asynchronous mpv close.
class EpisodeSourceHost extends StatefulWidget {
  const EpisodeSourceHost({super.key, required this.builder});
  final Widget Function(EpisodeHandoff?, bool Function(EpisodeHandoff)) builder;

  @override
  State<EpisodeSourceHost> createState() => _EpisodeSourceHostState();
}

class _EpisodeSourceHostState extends State<EpisodeSourceHost> {
  EpisodeHandoff? _next;
  bool _replacing = false;

  bool _replace(EpisodeHandoff request) {
    if (!mounted ||
        _replacing ||
        ModalRoute.of(context)?.isCurrent != true ||
        !EpisodeSources.valid(request.playback)) {
      return false;
    }
    setState(() {
      _next = request;
      _replacing = true;
    });
    request.released.whenComplete(() {
      if (mounted) setState(() => _replacing = false);
    });
    return true;
  }

  @override
  Widget build(BuildContext context) {
    if (_replacing) {
      return const Scaffold(
        body: SafeArea(
          child: Stack(
            children: [
              Center(child: CircularProgressIndicator()),
              BackButton(),
            ],
          ),
        ),
      );
    }
    if (_next != null && !EpisodeSources.valid(_next!.playback)) {
      return Scaffold(
        appBar: AppBar(),
        body: Center(
          child: Text(
            Localizations.localeOf(context).languageCode == 'es'
                ? 'La extensión ya no está disponible.'
                : 'Extension no longer available.',
          ),
        ),
      );
    }
    return KeyedSubtree(
      key: ObjectKey(_next),
      child: widget.builder(_next, _replace),
    );
  }
}
