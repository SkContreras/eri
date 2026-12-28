import 'dart:io';
import 'package:flutter/material.dart';
import 'package:get/get.dart' show Get, GetNavigation;
import 'package:jiruhub/edition.dart';
import 'package:jiruhub/views/dialogs/add_url_source_dialog.dart';
import 'package:jiruhub/views/pages/extension/extension_repo_page.dart';
import 'package:jiruhub/views/widgets/shell/guide_topics.dart';
import 'package:jiruhub/router/router.dart';

enum SourceChoice { repository, address }

Future<void> chooseFirstSource(BuildContext context) async {
  // The Store build has a different source policy and no public repository.
  final choice = isStoreEdition
      ? SourceChoice.address
      : await showDialog<SourceChoice>(
          context: context,
          builder: (_) => const FirstSourceDialog(),
        );
  if (!context.mounted || choice == null) return;
  if (choice == SourceChoice.address) {
    await showAddUrlSourceDialog(context: context);
  } else if (!isStoreEdition) {
    if (Platform.isAndroid) {
      await Get.to<void>(() => const ExtensionRepoPage());
    } else {
      router.push('/extension_repo');
    }
  }
}

class FirstSourceDialog extends StatelessWidget {
  const FirstSourceDialog({super.key});

  @override
  Widget build(BuildContext context) {
    final es = eriSpanish(context);
    String t(String a, String b) => es ? a : b;
    final colors = Theme.of(context).colorScheme;
    Widget option(
      SourceChoice choice,
      IconData icon,
      Color color,
      String title,
      String summary,
    ) {
      return Material(
        color: colors.surfaceContainerHighest.withValues(alpha: .48),
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () => Navigator.pop(context, choice),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
            child: Row(
              children: [
                Icon(icon, color: color, size: 25),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 5),
                      Text(
                        summary,
                        style: TextStyle(
                          color: colors.onSurfaceVariant,
                          fontSize: 14,
                          height: 1.4,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                const Icon(Icons.chevron_right_rounded),
              ],
            ),
          ),
        ),
      );
    }

    return Dialog(
      insetPadding: const EdgeInsets.all(14),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 510),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      t('Agrega tu primera fuente', 'Add your first source'),
                      style: const TextStyle(
                        fontSize: 23,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -.5,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: MaterialLocalizations.of(
                      context,
                    ).closeButtonTooltip,
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                t(
                  'Una fuente conecta Eri con un catálogo de títulos. ¿Cómo quieres agregarla?',
                  'A source connects Eri to a catalog of titles. How would you like to add one?',
                ),
                style: TextStyle(
                  fontSize: 15,
                  height: 1.4,
                  color: colors.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 20),
              if (!isStoreEdition) ...[
                option(
                  SourceChoice.repository,
                  Icons.inventory_2_outlined,
                  colors.primary,
                  t('Explorar el repositorio', 'Browse the repository'),
                  t(
                    'Elige una extensión de la lista y revisa sus datos antes de instalarla.',
                    'Pick an extension from the list and review it before installing.',
                  ),
                ),
                const SizedBox(height: 10),
              ],
              option(
                SourceChoice.address,
                Icons.add_link_rounded,
                colors.secondary,
                t('Ya tengo un enlace', 'I have a link'),
                t(
                  'Pega la dirección de un catálogo que tengas permiso para usar.',
                  'Paste the address of a catalog you have permission to use.',
                ),
              ),
              const SizedBox(height: 16),
              Text(
                t(
                  'Usa solo fuentes de confianza. Puedes revisarlas y quitarlas desde Extensiones.',
                  'Only use trusted sources. Review and remove them in Extensions.',
                ),
                style: TextStyle(
                  fontSize: 13,
                  color: colors.onSurfaceVariant,
                  height: 1.45,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
