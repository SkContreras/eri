import 'package:fluent_ui/fluent_ui.dart' as fluent;
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/views/pages/code_edit_page.dart';
import 'package:jiruhub/views/pages/extension/extension_settings_page.dart';
import 'package:jiruhub/router/router.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/views/community/shared_extension_card.dart';
import 'package:jiruhub/utils/i18n.dart';
import 'package:jiruhub/views/widgets/extension/source_icon.dart';
import 'package:jiruhub/views/widgets/platform_widget.dart';
import 'package:jiruhub/views/widgets/messenger.dart';
import 'package:jiruhub/services/external_browser_service.dart';
import 'package:path/path.dart' as path;

class ExtensionTile extends StatefulWidget {
  const ExtensionTile(this.extension, {super.key});
  final Extension extension;

  @override
  State<ExtensionTile> createState() => _ExtensionTileState();
}

class _ExtensionTileState extends State<ExtensionTile> {
  fluent.FlyoutController? _moreMenu;

  @override
  void dispose() {
    _moreMenu?.dispose();
    super.dispose();
  }

  bool _changingEnabled = false;

  Future<void> _setEnabled(bool value) async {
    setState(() => _changingEnabled = true);
    try {
      await ExtensionUtils.setEnabled(widget.extension.package, value, context: context);
    } catch (_) {
      if (mounted) {
        showPlatformSnackbar(
          context: context,
          content: 'extension.toggle-error'.i18n,
          severity: fluent.InfoBarSeverity.error,
        );
      }
    } finally {
      if (mounted) setState(() => _changingEnabled = false);
    }
  }

  String? get _reviewLabel =>
      ExtensionUtils.needsReview(widget.extension.package)
      ? (Localizations.localeOf(context).languageCode == 'es'
          ? 'Revisar para activar' : 'Review to enable')
      : null;

  String _toggleLabel(bool enabled) =>
      _reviewLabel ?? "${(enabled ? 'extension.disable' : 'extension.enable').i18n} ${widget.extension.name}";

  Widget _buildAndroid(BuildContext context) {
    final enabled = ExtensionUtils.isEnabled(widget.extension.package);
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surface.withValues(alpha: .68),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: scheme.primary.withValues(alpha: enabled ? .25 : .09)),
      ),
      clipBehavior: Clip.antiAlias,
      child: ListTile(
      contentPadding: const EdgeInsets.only(left: 12, right: 2),
      horizontalTitleGap: 10,
      leading: SizedBox(
        width: 35,
        height: 35,
        child: SourceIcon(
          widget.extension.name,
          widget.extension.icon,
          package: widget.extension.package,
          webSite: widget.extension.webSite,
          enabled: enabled,
          size: 35,
        ),
      ),
      title: Text(widget.extension.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
      subtitle: Text(
        _reviewLabel ?? [ExtensionUtils.typeToString(widget.extension.type), widget.extension.version,
          if (widget.extension.author.isNotEmpty) widget.extension.author].join('  ·  '),
        maxLines: 2, overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 12),
      ),
      onTap: () {
        Get.to<void>(ExtensionSettingsPage(package: widget.extension.package));
      },
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Tooltip(
            message: _toggleLabel(enabled),
            child: Switch(
              value: enabled,
              onChanged: _changingEnabled ? null : _setEnabled,
            ),
          ),
          _androidMenu(context),
        ],
      ),
    ));
  }

  Widget _androidMenu(BuildContext context) {
    return IconButton(
      onPressed: () {
        // 弹出菜单
        showModalBottomSheet<void>(
          context: context,
          builder: (context) {
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ListTile(
                  leading: const Icon(Icons.share_outlined),
                  title: Text(Localizations.localeOf(context).languageCode == 'es'
                      ? 'Compartir con un amigo' : 'Share with a friend'),
                  onTap: () {
                    Navigator.pop(context);
                    shareExtension(this.context, widget.extension.package);
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.code),
                  title: Text('extension.edit-code'.i18n),
                  onTap: () async {
                    Get.back<void>();
                    Get.to<void>(CodeEditPage(extension: widget.extension));
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.delete),
                  title: Text('common.uninstall'.i18n),
                  onTap: () {
                    ExtensionUtils.uninstall(widget.extension.package);
                    Get.back<void>();
                  },
                ),
              ],
            );
          },
        );
      },
      icon: const Icon(Icons.more_vert),
    );
  }

  Widget _buildDesktop(BuildContext context) {
    final moreFlyoutController = _moreMenu ??= fluent.FlyoutController();
    final enabled = ExtensionUtils.isEnabled(widget.extension.package);
    return fluent.Card(
      child: Row(
        children: [
          Expanded(
            flex: 3,
            child: Row(
              children: [
                // extension icon
                Container(
                  clipBehavior: Clip.antiAlias,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: SizedBox(
                    width: 45,
                    height: 45,
                    child: SourceIcon(
                      widget.extension.name,
                      widget.extension.icon,
                      package: widget.extension.package,
                      webSite: widget.extension.webSite,
                      enabled: enabled,
                      size: 45,
                    ),
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.extension.name,
                        style: const TextStyle(
                          fontSize: 17,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      Text(
                        _reviewLabel ?? widget.extension.author,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12,
                            color: _reviewLabel == null ? null : Theme.of(context).colorScheme.primary),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Expanded(child: Text(widget.extension.version)),
          Expanded(
            child: Text(ExtensionUtils.typeToString(widget.extension.type)),
          ),
          const Spacer(),
          fluent.Tooltip(
            message: _toggleLabel(enabled),
            child: fluent.ToggleSwitch(
              checked: enabled,
              onChanged: _changingEnabled ? null : _setEnabled,
            ),
          ),
          const SizedBox(width: 16),
          fluent.IconButton(
              // child: Padding(
              //   padding: const EdgeInsets.symmetric(
              //     horizontal: 20,
              //     vertical: 2,
              //   ),
              //   child: Text('common.settings'.i18n),
              // ),
              icon: const Icon(fluent.FluentIcons.settings),
              onPressed: () {
                router.push(Uri(
                  path: '/extension_settings',
                  queryParameters: {'package': widget.extension.package},
                ).toString());
              }),
          const SizedBox(width: 8),
          fluent.FlyoutTarget(
            controller: moreFlyoutController,
            child: fluent.IconButton(
              icon: const Icon(fluent.FluentIcons.more),
              onPressed: () {
                moreFlyoutController.showFlyout<void>(
                  autoModeConfiguration: fluent.FlyoutAutoConfiguration(
                    preferredMode: fluent.FlyoutPlacementMode.bottomLeft,
                  ),
                  builder: (context) {
                    return fluent.MenuFlyout(
                      items: [
                        fluent.MenuFlyoutItem(
                          leading: const Icon(Icons.share_outlined, size: 16),
                          text: Text(Localizations.localeOf(context).languageCode == 'es'
                              ? 'Compartir con un amigo' : 'Share with a friend'),
                          onPressed: () {
                            fluent.Flyout.of(context).close();
                            shareExtension(this.context, widget.extension.package);
                          },
                        ),
                        fluent.MenuFlyoutItem(
                          leading: const Icon(fluent.FluentIcons.code),
                          text: Text('extension.edit-code'.i18n),
                          onPressed: () async {
                            fluent.Flyout.of(context).close();
                            ExternalBrowserService.open(path.toUri(
                              '${ExtensionUtils.extensionsDir}/${widget.extension.package}.js',
                            ));
                          },
                        ),
                        fluent.MenuFlyoutItem(
                          leading: const Icon(fluent.FluentIcons.delete),
                          text: Text('common.uninstall'.i18n),
                          onPressed: () {
                            ExtensionUtils.uninstall(widget.extension.package);
                            fluent.Flyout.of(context).close();
                          },
                        ),
                      ],
                    );
                  },
                  barrierDismissible: true,
                  dismissWithEsc: true,
                );
              },
            ),
          )
        ],
      ),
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
