import 'dart:convert';
import 'package:jiruhub/data/services/public_source_page.dart';
import 'package:jiruhub/services/extension_repository.dart';
import 'package:jiruhub/views/widgets/messenger.dart';
import 'package:fluent_ui/fluent_ui.dart' as fluent;
import 'package:flutter/material.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/utils/application.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/utils/i18n.dart';
import 'package:jiruhub/utils/jiruhub_storage.dart';
import 'package:jiruhub/utils/request.dart';
import 'package:jiruhub/views/widgets/extension/source_icon.dart';
import 'package:jiruhub/views/widgets/platform_widget.dart';
import 'package:jiruhub/views/widgets/progress.dart';

class ExtensionCard extends StatefulWidget {
  const ExtensionCard({
    super.key,
    required this.name,
    required this.version,
    required this.icon,
    required this.package,
    required this.lang,
    required this.nsfw,
    required this.type,
    this.url,
    this.digest,
    this.bundled = false,
    this.officialIndex = false,
    this.webSite,
    this.license,
    this.description,
  });
  final String? icon;
  final String? url, digest;
  final bool bundled, officialIndex;
  final String name;
  final String version;
  final String package;
  final String lang;
  final ExtensionType type;
  final bool nsfw;
  final String? webSite;
  final String? license;
  final String? description;

  @override
  State<ExtensionCard> createState() => _ExtensionCardState();
}

class _ExtensionCardState extends State<ExtensionCard> {
  bool isLoading = false;
  bool isInstall = false;
  bool hasUpgrade = false;

  @override
  void initState() {
    super.initState();
    final installed = ExtensionUtils.installedExtensions[widget.package];
    isInstall = installed != null;
    hasUpgrade =
        installed != null &&
        (widget.bundled
            ? ApplicationUtils.isNewerVersion(widget.version, installed.version)
            : installed.version != widget.version);
  }

  Future<void> _install() async {
    if (isLoading) return;
    final card = widget;
    setState(() {
      isLoading = true;
    });
    try {
      final url =
          card.url ??
          '${JiruHubStorage.getSetting(SettingKey.jiruhubRepoUrl)}/repo/${card.package}.js';
      final digest = card.digest;
      late String script;
      if (card.officialIndex) {
        if (digest == null ||
            url !=
                '${ExtensionRepository.official}/extensions/${card.package}.js') {
          throw const FormatException('Missing catalog verification');
        }
        script = await ExtensionRepository.readScript({
          'package': card.package,
          'version': card.version,
          'sha256': digest,
          'url': url,
          'nsfw': card.nsfw,
        }, client: card.bundled ? null : dio);
      } else {
        // The author controls both a custom index and its checksums.
        // A checksum here checks the download, never the author's identity.
        script = await PublicSourcePage.readScript(url);
        if (digest != null) {
          script = ExtensionRepository.verifiedScript(
            package: card.package,
            version: card.version,
            bytes: utf8.encode(script),
            digest: digest,
            adult: card.nsfw,
          );
        }
      }
      if (!mounted) return;
      // Inject metadata header if missing (e.g. CDN cache serving old file)
      if (digest == null &&
          !script.contains('==JiruHubExtension==') &&
          !script.contains('==MiruExtension==') &&
          !script.contains('@package')) {
        final typeName = widget.type.toString().split('.').last;
        final header =
            '// ==MiruExtension==\n'
            '// @name         ${widget.name}\n'
            '// @version      ${widget.version}\n'
            '// @author       jephersonRD\n'
            '// @lang         ${widget.lang}\n'
            '// @license      ${widget.license ?? "MIT"}\n'
            '// @icon         ${widget.icon ?? ""}\n'
            '// @package      ${widget.package}\n'
            '// @type         $typeName\n'
            '// @webSite      ${widget.webSite ?? ""}\n'
            '// @description  ${widget.description ?? widget.name}\n'
            '// ==/MiruExtension==\n\n';
        script = header + script;
      }
      if (ExtensionUtils.parseExtension(script).package != card.package ||
          ExtensionUtils.internalPackage(card.package)) {
        throw const FormatException('Unexpected package');
      }
      // Installation handles its own error dialog. Download and verification
      // failures occur before that point and need a separate message.
      if (!await ExtensionUtils.installByScript(
        script,
        context,
        origin: Uri.tryParse(url),
        officialIndex: card.officialIndex,
      ))
        return;
      isInstall = true;
      hasUpgrade = false;
    } catch (error) {
      if (mounted) {
        showPlatformSnackbar(
          context: context,
          title: 'extension-install-error'.i18n,
          content:
              (error is FormatException
                      ? 'extension-repo.verification-error'
                      : 'extension-repo.error-tips')
                  .i18n,
          severity: fluent.InfoBarSeverity.error,
        );
      }
    } finally {
      if (mounted) setState(() => isLoading = false);
    }
  }

  Future<void> _uninstall() async {
    if (isLoading) return;
    setState(() => isLoading = true);
    try {
      await ExtensionUtils.uninstall(widget.package);
      isInstall = hasUpgrade = false;
    } catch (_) {
      if (mounted) {
        showPlatformSnackbar(
          context: context,
          title: 'common.error'.i18n,
          content: '${'common.uninstall'.i18n} · ${widget.name}',
          severity: fluent.InfoBarSeverity.error,
        );
      }
    } finally {
      if (mounted) setState(() => isLoading = false);
    }
  }

  Widget _metadata(Color? color, {bool showVersion = false}) {
    return DefaultTextStyle(
      style: TextStyle(fontSize: 12, color: color),
      child: Wrap(
        spacing: 8,
        children: [
          if (showVersion) Text(widget.version),
          Text(ExtensionUtils.typeToString(widget.type)),
          Text(widget.lang),
          if (widget.nsfw)
            const Text('18+', style: TextStyle(color: Colors.redAccent)),
        ],
      ),
    );
  }

  List<Widget> _actions({required bool desktop}) {
    if (isLoading) {
      return const [SizedBox(width: 25, height: 25, child: ProgressRing())];
    }
    Widget button(String label, VoidCallback action, {bool primary = false}) {
      final text = Text(label.i18n);
      if (desktop) return fluent.FilledButton(onPressed: action, child: text);
      return primary
          ? FilledButton(onPressed: action, child: text)
          : TextButton(onPressed: action, child: text);
    }

    if (!isInstall) return [button('common.install', _install, primary: true)];
    return [
      if (hasUpgrade) ...[
        button('extension-repo.upgrade', _install, primary: true),
        const SizedBox(width: 8),
      ],
      button('common.uninstall', _uninstall),
    ];
  }

  Widget _buildAndroid(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: colors.surface.withValues(alpha: .74),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: colors.primary.withValues(alpha: .18)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: SourceIcon(widget.name, widget.icon, package: widget.package,
                  webSite: widget.webSite, size: 46),
              ),
              const SizedBox(width: 12),
              Expanded(child: Text(widget.name, maxLines: 2, overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700))),
            ]),
            const SizedBox(height: 10),
            _metadata(colors.onSurfaceVariant, showVersion: true),
            const SizedBox(height: 10),
            Wrap(alignment: WrapAlignment.end, children: _actions(desktop: false)),
          ],
        ),
      ),
    );
  }

  Widget _buildDesktop(BuildContext context) {
    return fluent.Card(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Container(
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(8)),
            clipBehavior: Clip.antiAlias,
            child: SourceIcon(
              widget.name,
              widget.icon,
              package: widget.package,
              webSite: widget.webSite,
              size: 56,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            widget.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 17),
          ),
          _metadata(fluent.FluentTheme.of(context).inactiveColor),
          Wrap(
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: Text(
                  widget.version,
                  style: const TextStyle(fontSize: 12),
                ),
              ),
              ..._actions(desktop: true),
            ],
          ),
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
