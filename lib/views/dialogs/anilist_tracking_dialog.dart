import 'dart:io';

import 'package:flutter/material.dart';
import 'package:jiruhub/controllers/detail_controller.dart';
import 'package:jiruhub/data/providers/anilist_provider.dart';
import 'package:jiruhub/views/dialogs/date_tile_dialog.dart';
import 'package:jiruhub/views/dialogs/number_tile_dialog.dart';
import 'package:jiruhub/views/dialogs/switch_tile_dialog.dart';
import 'package:jiruhub/views/widgets/button.dart';
import 'package:jiruhub/views/widgets/messenger.dart';
import 'package:jiruhub/views/widgets/platform_widget.dart';
import 'package:fluent_ui/fluent_ui.dart' as fluent;
import 'package:jiruhub/views/widgets/progress.dart';
import 'package:jiruhub/utils/i18n.dart';

class AnilistTrackingDialog extends StatefulWidget {
  const AnilistTrackingDialog({
    super.key,
    required this.anilistType,
    required this.controller,
    required this.mediaId,
  });
  final AnilistType anilistType;
  final DetailPageController controller;
  final String mediaId;

  @override
  State<AnilistTrackingDialog> createState() => _AnilistTrackingDialogState();
}

class _AnilistTrackingDialogState extends State<AnilistTrackingDialog> {
  DetailPageController get c => widget.controller;
  late final status = {
    for (final child in AnilistMediaListStatus.values)
      AniListProvider.mediaListStatusToTranslate(
        child,
        widget.anilistType,
      ): child,
  };

  AnilistMediaListStatus selectStatus = AnilistMediaListStatus.current;
  int? episodes = 0;
  int? maxEpisodes = 0;
  double? score = 0;
  DateTime? startDate;
  DateTime? endDate;
  bool loading = true;
  bool _loaded = false, _saving = false;
  late final String _account = AniListProvider.anilistToken;
  late final String _owner = AniListProvider.userid;

  bool get _current => !c.isClosed && _account.isNotEmpty &&
      _account == AniListProvider.anilistToken &&
      _owner == AniListProvider.userid && widget.mediaId == c.trackingMediaId;

  @override
  void initState() {
    super.initState();
    _initData();
  }

  Future<void> _initData() async {
    if (!loading) setState(() => loading = true);
    Map<String, Object?>? media;
    try {
      if (_current) media = await AniListProvider.getMediaList(widget.mediaId);
    } catch (_) {
      // Keep confirmation disabled until the current record can be verified.
    }
    if (!mounted) return;
    final entry = media?['mediaListEntry'];
    final total = media?['episodes'];
    setState(() {
      loading = false;
      if (!_current || media == null || media['id']?.toString() != widget.mediaId ||
          !media.containsKey('mediaListEntry') ||
          (entry != null && (entry is! Map || entry['mediaId']?.toString() != widget.mediaId))) {
        return;
      }
      _loaded = true;
      maxEpisodes = total is int ? total : null;
      if (entry is! Map<String, Object?>) return;
      final status = entry['status'];
      if (status is String) selectStatus = AniListProvider.stringToMediaListStatus(status);
      final progress = entry['progress'];
      episodes = progress is int ? progress : null;
      final rating = entry['score'];
      score = rating is num ? rating.toDouble() : null;
      startDate = _readDate(entry['startedAt']);
      endDate = _readDate(entry['completedAt']);
    });
  }

  DateTime? _readDate(Object? value) => switch (value) {
    {'year': final int year, 'month': final int month, 'day': final int day} =>
      DateTime(year, month, day),
    _ => null,
  };

  Widget _loadError() => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      Text('anilist.progress-load-error'.i18n),
      if (_current)
        PlatformTextButton(onPressed: _initData, child: Text('common.retry'.i18n)),
      if (Platform.isAndroid)
        PlatformTextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text('common.close'.i18n),
        ),
    ],
  );

  Widget _buildAndroidContent(BuildContext context) {
    if (loading) {
      return const SizedBox(
        height: 100,
        child: Center(
          child: ProgressRing(),
        ),
      );
    }
    if (!_loaded) return _loadError();
    return Padding(
      padding: const EdgeInsets.only(bottom: 20, left: 20, right: 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            "anilist.title".i18n,
            style: const TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 8),
          Card(
            elevation: 0,
            clipBehavior: Clip.antiAlias,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: SizedBox(
                        width: double.infinity,
                        height: 60,
                        child: SwitchTileDialog(
                          title: "anilist.status".i18n,
                          value: selectStatus,
                          buildOptions: status,
                          onSelected: (value) {
                            setState(() {
                              selectStatus = value;
                            });
                          },
                          onClear: () {
                            setState(
                              () {
                                selectStatus = AnilistMediaListStatus.current;
                              },
                            );
                          },
                        ),
                      ),
                    ),
                    Expanded(
                      child: SizedBox(
                        width: double.infinity,
                        height: 60,
                        child: NumberTileDialog(
                          title: "anilist.episodes".i18n,
                          value: episodes,
                          max: maxEpisodes,
                          integerOnly: true,
                          min: 0,
                          onChange: (value) {
                            setState(() {
                              episodes = value.toInt();
                            });
                          },
                          onClear: () {
                            setState(() {
                              episodes = 0;
                            });
                          },
                        ),
                      ),
                    ),
                    Expanded(
                      child: SizedBox(
                        width: double.infinity,
                        height: 60,
                        child: NumberTileDialog(
                          title: "anilist.score".i18n,
                          value: score,
                          max: 10,
                          min: 0,
                          onChange: (value) {
                            setState(() {
                              score = value;
                            });
                          },
                          onClear: () {
                            setState(() {
                              score = 0;
                            });
                          },
                        ),
                      ),
                    ),
                  ],
                ),
                Row(
                  children: [
                    Expanded(
                      child: SizedBox(
                        width: double.infinity,
                        height: 60,
                        child: DateTileDialog(
                          title: "anilist.start-date".i18n,
                          value: startDate,
                          onChange: (value) {
                            setState(() {
                              startDate = value;
                            });
                          },
                          onClear: () {
                            setState(() {
                              startDate = null;
                            });
                          },
                        ),
                      ),
                    ),
                    Expanded(
                      child: SizedBox(
                        width: double.infinity,
                        height: 60,
                        child: DateTileDialog(
                          title: "anilist.end-date".i18n,
                          value: endDate,
                          onChange: (value) {
                            setState(() {
                              endDate = value;
                            });
                          },
                          onClear: () {
                            setState(() {
                              endDate = null;
                            });
                          },
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              for (final child in _buildAction()) ...[
                Padding(
                  padding: const EdgeInsets.only(left: 5),
                  child: child,
                )
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildDesktopContent(BuildContext context) {
    if (loading) {
      return const SizedBox(
        height: 100,
        child: Center(
          child: ProgressRing(),
        ),
      );
    }
    if (!_loaded) return _loadError();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text("anilist.status".i18n),
        const SizedBox(height: 8),
        fluent.ComboBox<AnilistMediaListStatus>(
          value: selectStatus,
          items: [
            for (final child in status.entries)
              fluent.ComboBoxItem(
                value: child.value,
                child: Text(child.key),
              ),
          ],
          onChanged: (value) {
            setState(() {
              selectStatus = value!;
            });
          },
        ),
        const SizedBox(height: 8),
        Text("anilist.episodes".i18n),
        const SizedBox(height: 8),
        fluent.NumberBox(
          min: 0,
          max: maxEpisodes,
          value: episodes,
          onChanged: (value) {
            setState(() {
              episodes = value;
            });
          },
          mode: fluent.SpinButtonPlacementMode.inline,
        ),
        const SizedBox(height: 8),
        Text("anilist.score".i18n),
        const SizedBox(height: 8),
        fluent.NumberBox(
          min: 0,
          max: 10,
          smallChange: 0.5,
          value: score,
          onChanged: (value) {
            setState(() {
              score = value;
            });
          },
          mode: fluent.SpinButtonPlacementMode.inline,
        ),
        const SizedBox(height: 8),
        Text("anilist.start-date".i18n),
        const SizedBox(height: 8),
        Row(
          children: [
            fluent.DatePicker(
              selected: startDate,
              onChanged: (value) {
                setState(() {
                  startDate = value;
                });
              },
            ),
            const SizedBox(width: 8),
            fluent.IconButton(
              icon: const Icon(Icons.clear),
              onPressed: () {
                setState(() {
                  startDate = null;
                });
              },
            ),
          ],
        ),
        const SizedBox(height: 8),
        Text("anilist.end-date".i18n),
        const SizedBox(height: 8),
        Row(
          children: [
            fluent.DatePicker(
              selected: endDate,
              onChanged: (value) {
                setState(() {
                  endDate = value;
                });
              },
            ),
            const SizedBox(width: 8),
            fluent.IconButton(
              icon: const Icon(Icons.clear),
              onPressed: () {
                setState(() {
                  endDate = null;
                });
              },
            ),
          ],
        )
      ],
    );
  }

  List<Widget> _buildAction() {
    return [
      PlatformTextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: Text('common.cancel'.i18n),
      ),
      if (c.aniListID.value == widget.mediaId)
        PlatformTextButton(
          onPressed: _saving ? null : () async {
            if (!_current || c.aniListID.value != widget.mediaId) return;
            c.aniListID.value = '';
            try {
              await c.saveAniListIds();
              if (mounted) Navigator.of(context).pop();
            } catch (_) {
              if (c.aniListID.value.isEmpty) c.aniListID.value = widget.mediaId;
              if (mounted) showPlatformSnackbar(context: context, content: 'settings.save-failed'.i18n);
            }
          },
          child: Text('anilist.unbind'.i18n),
        ),
      PlatformFilledButton(
        onPressed: !_loaded || _saving ? null : () async {
          if (_saving) return;
          if (!_current) {
            showPlatformSnackbar(context: context, content: 'anilist.sync-error'.i18n);
            return;
          }
          setState(() => _saving = true);
          try {
            await AniListProvider.editList(
              status: selectStatus,
              endDate: endDate,
              score: score,
              progress: episodes,
              mediaId: widget.mediaId,
              startDate: startDate,
            );
          } catch (_) {
            if (mounted) {
              setState(() => _saving = false);
              showPlatformSnackbar(
                context: context,
                content: 'settings.save-failed'.i18n,
                severity: fluent.InfoBarSeverity.error,
              );
              return;
            }
          }
          if (mounted) {
            Navigator.of(context).pop();
          }
        },
        child: Text('common.confirm'.i18n),
      ),
    ];
  }

  Widget _buildAndroid(BuildContext context) {
    return _buildAndroidContent(context);
  }

  Widget _buildDesktop(BuildContext context) {
    return fluent.ContentDialog(
      title: Text('anilist.title'.i18n),
      constraints: const BoxConstraints(maxWidth: 375),
      content: _buildDesktopContent(context),
      actions: _buildAction(),
    );
  }

  @override
  Widget build(BuildContext context) {
    return PlatformBuildWidget(
      androidBuilder: _buildAndroid,
      desktopBuilder: _buildDesktop,
    );
  }
}
