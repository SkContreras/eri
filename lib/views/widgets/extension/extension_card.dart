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

  Widget _buildAndroid(BuildContext context) {
    return ListTile(
      leading: SizedBox(
        width: 35,
        height: 35,
        child: SourceIcon(
          widget.name,
          widget.icon,
          package: widget.package,
          webSite: widget.webSite,
          size: 35,
        ),
      ),
      title: Text(widget.name),
      subtitle: DefaultTextStyle(
        style: TextStyle(
          fontSize: 12,
          color: Theme.of(context).textTheme.bodySmall!.color,
        ),
        child: Row(
          children: [
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Text(widget.version),
            ),
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Text(ExtensionUtils.typeToString(widget.type)),
            ),
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Text(widget.lang),
            ),
            if (widget.nsfw)
              const Padding(
                padding: EdgeInsets.only(right: 8),
                child: Text('18+', style: TextStyle(color: Colors.redAccent)),
              ),
          ],
        ),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (isLoading)
            const SizedBox(width: 25, height: 25, child: ProgressRing())
          else if (isInstall) ...[
            if (hasUpgrade)
              FilledButton(
                child: Text('extension-repo.upgrade'.i18n),
                onPressed: _install,
              ),
            const SizedBox(width: 8),
            if (isInstall)
              TextButton(
                child: Text('common.uninstall'.i18n),
                onPressed: () async {
                  await ExtensionUtils.uninstall(widget.package);
                  if (!mounted) return;
                  setState(() {
                    isInstall = false;
                  });
                },
              ),
          ] else
            TextButton(onPressed: _install, child: Text('common.install'.i18n)),
        ],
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
          DefaultTextStyle(
            style: TextStyle(
              fontSize: 12,
              color: fluent.FluentTheme.of(context).inactiveColor,
            ),
            child: Wrap(
              children: [
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: Text(ExtensionUtils.typeToString(widget.type)),
                ),
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: Text(widget.lang),
                ),
                if (widget.nsfw)
                  const Padding(
                    padding: EdgeInsets.only(right: 8),
                    child: Text(
                      '18+',
                      style: TextStyle(color: Colors.redAccent),
                    ),
                  ),
              ],
            ),
          ),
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
              if (isLoading)
                const SizedBox(width: 25, height: 25, child: ProgressRing())
              else if (isInstall) ...[
                if (hasUpgrade)
                  fluent.FilledButton(
                    child: Text('extension-repo.upgrade'.i18n),
                    onPressed: _install,
                  ),
                const SizedBox(width: 8),
                if (isInstall)
                  fluent.FilledButton(
                    child: Text('common.uninstall'.i18n),
                    onPressed: () async {
                      await ExtensionUtils.uninstall(widget.package);
                      if (!mounted) return;
                      setState(() {
                        isInstall = false;
                      });
                    },
                  ),
              ] else
                fluent.FilledButton(
                  onPressed: _install,
                  child: Text('common.install'.i18n),
                ),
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
