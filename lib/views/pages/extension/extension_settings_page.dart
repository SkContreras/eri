import 'package:jiruhub/views/pages/extension/extension_web_page.dart';
import 'package:jiruhub/data/services/search_source_access.dart';
import 'dart:convert';
import 'dart:io';
import 'package:jiruhub/services/media/episode_engines.dart';
import 'package:jiruhub/models/extension.dart' show ExtensionType;

import 'package:flutter/material.dart';
import 'package:fluent_ui/fluent_ui.dart' as fluent;
import 'package:get/get.dart';
import 'package:jiruhub/models/extension_setting.dart';
import 'package:jiruhub/views/pages/code_edit_page.dart';
import 'package:jiruhub/controllers/extension/extension_settings_controller.dart';
import 'package:jiruhub/views/widgets/extension/info_card.dart';
import 'package:jiruhub/router/router.dart';
import 'package:jiruhub/data/services/database_service.dart';
import 'package:jiruhub/utils/extension.dart';
import 'package:jiruhub/views/community/shared_extension_card.dart';
import 'package:jiruhub/utils/i18n.dart';
import 'package:jiruhub/utils/layout.dart';
import 'package:jiruhub/utils/request.dart';
import 'package:jiruhub/views/widgets/extension/source_icon.dart';
import 'package:jiruhub/views/widgets/card_tile.dart';
import 'package:jiruhub/views/widgets/messenger.dart';
import 'package:jiruhub/views/widgets/platform_widget.dart';
import 'package:jiruhub/views/widgets/progress.dart';
import 'package:jiruhub/views/widgets/settings/settings_input_tile.dart';
import 'package:jiruhub/views/widgets/settings/settings_radios_tile.dart';
import 'package:jiruhub/views/widgets/settings/settings_switch_tile.dart';
import 'package:jiruhub/views/widgets/settings/settings_tile.dart';

class ExtensionSettingsPage extends StatefulWidget {
  const ExtensionSettingsPage({
    super.key,
    required this.package,
  });
  final String package;

  @override
  State<ExtensionSettingsPage> createState() => _ExtensionSettingsPageState();
}

class _ExtensionSettingsPageState extends State<ExtensionSettingsPage> {
  late ExtensionSettingsPageController c;

  @override
  void initState() {
    c = Get.put(
      ExtensionSettingsPageController(widget.package),
      tag: widget.package,
    );
    super.initState();
  }

  @override
  void dispose() {
    Get.delete<ExtensionSettingsPageController>(tag: widget.package);
    super.dispose();
  }

  List<Widget> settingsContent() {
    final es = Localizations.localeOf(context).languageCode == 'es';
    final ext = c.extension.value;
    final mobile = Platform.isAndroid && ext != null
        ? EpisodeEngines.load(widget.package, ext.webSite) : null;
    final list = <Widget>[
      SettingsTile(
        isCard: true,
        title: es ? 'Compartir con un amigo' : 'Share with a friend',
        trailing: const Icon(Icons.share_outlined, size: 19),
        onTap: () => shareExtension(context, widget.package),
      ),
      if (mobile != null && mobile.favorite != null)
        SettingsTile(isCard: true,
          title: es ? 'Olvidar servidor favorito' : 'Forget favorite server',
          buildSubtitle: () => es ? 'Usar el servidor que elija la extensión.' : 'Use the extension’s default server.',
          onTap: () async {
            await mobile.pin(null);
            if (mounted) setState(() {});
          }),
      SettingsSwitchTile(
        isCard: true,
        title: es ? 'Usar icono local' : 'Use local icon',
        buildSubtitle: () => es
            ? 'Mostrar el símbolo de esta extensión sin solicitar el icono al sitio.'
            : 'Show the built-in symbol without requesting this site’s icon.',
        buildValue: () => SourceIcon.local(widget.package),
        onChanged: (value) async {
          try {
            await SourceIcon.setLocal(widget.package, value);
          } catch (_) {
            if (mounted) showPlatformSnackbar(context: context,
              content: es ? 'No se guardó la preferencia.' : 'Could not save preference.');
          }
          if (mounted) setState(() {});
        },
      ),
    ];

    for (final setting in c.settings) {
      if (setting.type == ExtensionSettingType.input) {
        list.add(SettingsIntpuTile(
          isCard: true,
          title: setting.title,
          onChanged: (value) async {
            await DatabaseService.putExtensionSetting(
              setting.package,
              setting.key,
              value,
            );
            setting.value = value;
            if (Platform.isAndroid) {
              // 如果是安卓，需要触发一下更新
              setState(() {});
            }
          },
          buildText: () {
            return setting.value ?? setting.defaultValue;
          },
          buildSubtitle: () {
            if (Platform.isAndroid) {
              return '${setting.value ?? setting.defaultValue}\n${setting.description ?? ''}';
            }
            return setting.description ?? '';
          },
        ));
      }
      if (setting.type == ExtensionSettingType.radio) {
        final Object? options = jsonDecode(setting.options ?? '{}');
        if (options is! Map<String, Object?>) continue;
        final map = {
          for (final entry in options.entries)
            if (entry.value case final String value) entry.key: value,
        };
        list.add(SettingsRadiosTile(
          isCard: true,
          title: setting.title,
          itemNameValue: () {
            return map;
          }(),
          buildSubtitle: () => setting.description ?? '',
          applyValue: (value) {
            DatabaseService.putExtensionSetting(
              setting.package,
              setting.key,
              value,
            );
            setting.value = value;
            setState(() {});
          },
          buildGroupValue: () => setting.value ?? setting.defaultValue,
        ));
      }
      if (setting.type == ExtensionSettingType.toggle) {
        list.add(SettingsSwitchTile(
          isCard: true,
          title: setting.title,
          onChanged: (value) {
            DatabaseService.putExtensionSetting(
              setting.package,
              setting.key,
              value.toString(),
            );
            setting.value = value.toString();
          },
          buildSubtitle: () => setting.description ?? '',
          buildValue: () {
            return (setting.value ?? setting.defaultValue).toLowerCase() ==
                'true';
          },
        ));
      }
      list.add(const SizedBox(height: 8));
    }
    return list;
  }

  Widget _buildAndroid(BuildContext context) {
    return Obx(() {
      if (c.extension.value == null) {
        return const Center(
          child: ProgressRing(),
        );
      }
      final extension = c.extension.value!;

      final content = SingleChildScrollView(
        child: Column(
          children: [
            const SizedBox(height: 30),
            Center(
              child: Container(
                height: 100,
                width: 100,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(10),
                ),
                clipBehavior: Clip.antiAlias,
                child: SourceIcon(
                  extension.name,
                  extension.icon,
                  package: extension.package,
                  webSite: extension.webSite,
                  enabled: ExtensionUtils.isEnabled(extension.package),
                  size: 100,
                ),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              extension.name,
              style: Theme.of(context).textTheme.titleLarge,
            ),
            Text(
              extension.package,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 30),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Wrap(
                children: [
                  InfoCard(
                    icon: Icons.person,
                    title: 'extension-info.author'.i18n,
                    content: extension.author,
                  ),
                  InfoCard(
                    icon: Icons.info,
                    title: 'extension-info.version'.i18n,
                    content: extension.version,
                  ),
                  InfoCard(
                    icon: Icons.language,
                    title: 'extension-info.language'.i18n,
                    content: extension.lang,
                  ),
                  InfoCard(
                    icon: Icons.description,
                    title: 'extension-info.license'.i18n,
                    content: extension.license,
                  ),
                  InfoCard(
                    icon: Icons.link,
                    title: 'extension-info.original-site'.i18n,
                    content: extension.webSite,
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () async {
                        await ExtensionUtils.uninstall(extension.package);
                        Get.back<void>();
                      },
                      child: Text('common.uninstall'.i18n),
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: FilledButton(
                      onPressed: () {
                        Get.to<void>(CodeEditPage(extension: extension));
                      },
                      child: Text('extension.edit-code'.i18n),
                    ),
                  )
                ],
              ),
            ),
            if (!LayoutUtils.isTablet) ...[
              const Divider(),
              SettingsTile(
                isCard: true,
                title: 'cookie-clean.title'.i18n,
                buildSubtitle: () => 'cookie-clean.subtitle'.i18n,
                trailing: TextButton(
                  child: Text('cookie-clean.clean'.i18n),
                  onPressed: () {
                    MiruRequest.cleanCookie(extension.webSite);
                    showPlatformSnackbar(
                      context: context,
                      content: 'cookie-clean.success'.i18n,
                    );
                  },
                ),
              ),
              ...settingsContent(),
            ]
          ],
        ),
      );

      return Scaffold(
        appBar: AppBar(
          title: Text('extension-info.title'.i18n),
        ),
        body: LayoutUtils.isTablet
            ? Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: content),
                  Expanded(
                    child: SingleChildScrollView(
                      child: Column(
                        children: [
                          SettingsTile(
                            isCard: true,
                            title: 'cookie-clean.title'.i18n,
                            buildSubtitle: () => 'cookie-clean.subtitle'.i18n,
                            trailing: TextButton(
                              child: Text('cookie-clean.clean'.i18n),
                              onPressed: () {
                                MiruRequest.cleanCookie(extension.webSite);
                                showPlatformSnackbar(
                                  context: context,
                                  content: 'cookie-clean.success'.i18n,
                                );
                              },
                            ),
                          ),
                          ...settingsContent(),
                        ],
                      ),
                    ),
                  ),
                ],
              )
            : content,
      );
    });
  }

  Widget _buildDesktop(BuildContext context) {
    return Obx(() {
      if (c.extension.value == null) {
        return const Center(
          child: ProgressRing(),
        );
      }

      final extension = c.extension.value!;
      return Padding(
        padding: const EdgeInsets.all(16),
        child: LayoutBuilder(builder: ((context, constraints) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (constraints.maxWidth > 800)
                SizedBox(
                  width: 320,
                  child: fluent.Card(
                    borderRadius: BorderRadius.circular(10),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Container(
                          height: 100,
                          width: 100,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(10),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: SourceIcon(
                            extension.name,
                            extension.icon,
                            package: extension.package,
                            webSite: extension.webSite,
                            enabled: ExtensionUtils.isEnabled(extension.package),
                            size: 100,
                          ),
                        ),
                        const SizedBox(height: 16),
                        SelectableText(
                          extension.name,
                          style: fluent.FluentTheme.of(context)
                              .typography
                              .bodyLarge,
                        ),
                        Text(
                          extension.package,
                          style: fluent.FluentTheme.of(context).typography.body,
                        ),
                        const SizedBox(height: 16),
                        fluent.FilledButton(
                          onPressed: () async {
                            await ExtensionUtils.uninstall(extension.package);
                            router.pop();
                          },
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 16, vertical: 2),
                            child: Text('common.uninstall'.i18n),
                          ),
                        ),
                        const SizedBox(height: 50),
                        fluent.Card(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 4,
                          ),
                          borderRadius: BorderRadius.circular(100),
                          child: Text(
                            ExtensionUtils.typeToString(extension.type),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.only(left: 16),
                  child: Obx(
                    () => Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (extension.type == ExtensionType.bangumi && EpisodeEngines.supported) ...[
                          _EpisodeSettings(key: ValueKey(extension.package), package: extension.package,
                              site: extension.webSite),
                          const SizedBox(height: 16),
                        ],
                        if (extension.description != null) ...[
                          CardTile(
                            title: 'extension-info.description'.i18n,
                            child: SelectableText(
                              extension.description!,
                            ),
                          ),
                          const SizedBox(height: 16),
                        ],
                        CardTile(
                          title: 'extension-info.other-information'.i18n,
                          child: Wrap(
                            children: [
                              InfoCard(
                                icon: fluent.FluentIcons.contact,
                                title: 'extension-info.author'.i18n,
                                content: extension.author,
                              ),
                              InfoCard(
                                icon: fluent.FluentIcons.code,
                                title: 'extension-info.version'.i18n,
                                content: extension.version,
                              ),
                              InfoCard(
                                icon: fluent.FluentIcons.locale_language,
                                title: 'extension-info.language'.i18n,
                                content: extension.lang,
                              ),
                              InfoCard(
                                icon: fluent.FluentIcons.page,
                                title: 'extension-info.license'.i18n,
                                content: extension.license,
                              ),
                              InfoCard(
                                icon: fluent.FluentIcons.globe,
                                title: 'extension-info.original-site'.i18n,
                                content: extension.webSite,
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 16),
                        Text(
                          'common.settings'.i18n,
                          style: fluent.FluentTheme.of(context)
                              .typography
                              .subtitle,
                        ),
                        const SizedBox(height: 16),
                        SettingsTile(
                          isCard: true,
                          title: 'cookie-clean.title'.i18n,
                          buildSubtitle: () => 'cookie-clean.subtitle'.i18n,
                          trailing: fluent.FilledButton(
                            child: Text('cookie-clean.clean'.i18n),
                            onPressed: () {
                              MiruRequest.cleanCookie(extension.webSite);
                              showPlatformSnackbar(
                                context: context,
                                content: 'cookie-clean.success'.i18n,
                                severity: fluent.InfoBarSeverity.success,
                              );
                            },
                          ),
                        ),
                        const SizedBox(height: 8),
                        ...settingsContent(),
                        const SizedBox(height: 16),
                      ],
                    ),
                  ),
                ),
              )
            ],
          );
        })),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    return PlatformBuildWidget(
      androidBuilder: _buildAndroid,
      desktopBuilder: _buildDesktop,
    );
  }
}

class _EpisodeSettings extends StatefulWidget {
  const _EpisodeSettings({super.key, required this.package, required this.site});
  final String package, site;
  @override
  State<_EpisodeSettings> createState() => _EpisodeSettingsState();
}

class _EpisodeSettingsState extends State<_EpisodeSettings> {
  late final prefs = EpisodeEngines.load(widget.package, widget.site);
  bool clearing = false;
  Future<void> _save() async {
    await prefs.save();
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final es = Localizations.localeOf(context).languageCode == 'es';
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      SettingsRadiosTile<EpisodeEngine>(
        isCard: true,
        title: es ? 'Reproductor de episodios' : 'Episode player',
        itemNameValue: {
          es ? 'Automático' : 'Automatic': EpisodeEngine.auto,
          'MPV': EpisodeEngine.native,
          es ? 'Web integrado' : 'Embedded web': EpisodeEngine.web,
          es ? 'Navegador externo' : 'External browser': EpisodeEngine.browser,
        },
        buildGroupValue: () => prefs.preferred,
        buildSubtitle: () => es ? 'Se aplica a los episodios compatibles al usar el reproductor de Sameeri.'
            : 'Applies to compatible episodes when using the Sameeri player.',
        applyValue: (value) async { prefs.preferred = value; await _save(); },
      ),
      if (prefs.favorite != null)
        SettingsTile(isCard: true,
          title: es ? 'Olvidar servidor favorito' : 'Forget favorite server',
          buildSubtitle: () => es ? 'Volver a la selección de esta extensión.' : 'Use the extension’s default choice.',
          onTap: () async {
            await prefs.pin(null);
            if (mounted) setState(() {});
          }),
      SettingsRadiosTile<EpisodeSessionMode>(
        isCard: true,
        title: es ? 'Cookies y sesión web' : 'Web cookies and session',
        itemNameValue: {
          es ? 'Temporal' : 'Temporary': EpisodeSessionMode.temporary,
          es ? 'Conservar sesión' : 'Keep session': EpisodeSessionMode.persistent,
          es ? 'Desactivar web integrada' : 'Disable embedded web': EpisodeSessionMode.disabled,
        },
        buildGroupValue: () => prefs.sessions,
        buildSubtitle: () => es ? 'El catálogo, las fichas y los episodios usan el perfil de esta extensión. La sesión temporal se borra al cerrar el visor.'
            : 'Catalog, details and episodes use this extension’s profile. Temporary data is cleared when the viewer closes.',
        applyValue: (value) async { prefs.sessions = value; await _save(); },
      ),
      if (!clearing && SearchSourceAccess.canOpen(widget.package) && extensionDocument(widget.site) != null)
        SettingsTile(isCard: true,
          title: prefs.sessions == EpisodeSessionMode.disabled
              ? (es ? 'Abrir catálogo en navegador externo' : 'Open catalog in external browser')
              : (es ? 'Abrir catálogo web' : 'Open web catalog'),
          buildSubtitle: () => widget.site,
          onTap: () => openExtensionWeb(context, widget.package)),
      SettingsSwitchTile(isCard: true, title: es ? 'Recordar el motor por servidor' : 'Remember player per server',
        buildSubtitle: () => es ? 'En automático, recuerda durante siete días qué motor reprodujo el video.'
            : 'In automatic mode, remember confirmed playback for seven days.',
        buildValue: () => prefs.remember,
        onChanged: (bool value) async { prefs.remember = value; await _save(); }),
      SettingsTile(isCard: true, title: es ? 'Datos del reproductor web' : 'Web player data',
        buildSubtitle: () => es ? 'Borra las sesiones y los motores recordados de esta extensión.'
            : 'Clear saved sessions and player history for this extension.',
        trailing: fluent.Button(
          onPressed: clearing ? null : () async {
            setState(() => clearing = true);
            bool ok = false;
            try { await prefs.clear(); ok = true; } catch (_) {}
            if (!context.mounted) return;
            setState(() => clearing = false);
            showPlatformSnackbar(context: context, content: ok
                ? (es ? 'Datos del reproductor borrados.' : 'Player data cleared.')
                : (es ? 'Cierra el episodio antes de borrar los datos.' : 'Close the episode before clearing data.'));
          },
          child: Text(es ? 'Borrar' : 'Clear'),
        ),
      ),
    ]);
  }
}
