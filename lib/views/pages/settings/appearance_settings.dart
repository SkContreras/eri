import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:jiruhub/services/accounts/appearance.dart';
import 'package:jiruhub/views/widgets/settings/settings_category_layout.dart';

class AppearanceSettings extends StatelessWidget {
  const AppearanceSettings({super.key, required this.es});
  final bool es;
  String t(String a, String b) => es ? a : b;
  @override
  Widget build(BuildContext context) {
    final style = Appearance.shared;
    return Obx(() {
      final data = style.values.value;
      final choices = {
        'auto': (t('Automática', 'Automatic'), 0xff73e4d0),
        'neutral': (t('Oscuro neutro', 'Neutral dark'), 0xffc6cee0),
        'neon': (t('Morado neón', 'Neon purple'), 0xffb99aff),
        'amber': (t('Ámbar', 'Amber'), 0xffffae67),
      };
      return SettingsSection(
        icon: Icons.grid_view_rounded,
        title: t('Columnas del catálogo', 'Catalog columns'),
        subTitle: t(
          'Se aplica a las cuadrículas de búsqueda, Inicio y favoritos. Las pantallas pequeñas muestran menos columnas. Los carruseles mantienen su tamaño.',
          'Applies to search, Home and favorites grids. Small screens show fewer columns. Carousels retain their size.',
        ),
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                for (final n in [4, 6, 8])
                  ChoiceChip(
                    label: Text('$n'),
                    selected: data['columns'] == n,
                    onSelected: (_) => style.update({'columns': n}),
                  ),
              ],
            ),
            const SizedBox(height: 18),
            Text(
              t('Paleta de colores', 'Color palette'),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                for (final item in choices.entries)
                  ChoiceChip(
                    avatar: CircleAvatar(backgroundColor: Color(item.value.$2)),
                    label: Text(item.value.$1),
                    selected: data['palette'] == item.key,
                    onSelected: (_) =>
                        style.update({'palette': item.key, 'accent': null}),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: 240,
              child: TextFormField(
                key: ValueKey(data['accent']),
                initialValue: data['accent'] as String?,
                decoration: InputDecoration(
                  labelText: t('Acento personalizado', 'Custom accent'),
                  hintText: '#B99AFF',
                  suffixIcon: IconButton(
                    icon: const Icon(Icons.clear),
                    tooltip: t('Quitar acento', 'Clear accent'),
                    onPressed: () => style.update({'accent': null}),
                  ),
                ),
                autovalidateMode: AutovalidateMode.onUserInteraction,
                validator: (v) =>
                    v == null ||
                        v.isEmpty ||
                        Appearance.valid({'accent': v}).isNotEmpty
                    ? null
                    : t('Usa el formato #RRGGBB', 'Use #RRGGBB'),
                onChanged: (v) {
                  if (v.isEmpty || Appearance.valid({'accent': v}).isNotEmpty) {
                    style.update({'accent': v.isEmpty ? null : v});
                  }
                },
              ),
            ),
            const SizedBox(height: 14),
            TextButton.icon(
              icon: const Icon(Icons.restore),
              onPressed: () => style.update(Appearance.defaults),
              label: Text(
                t('Restablecer valores por defecto', 'Restore defaults'),
              ),
            ),
          ],
        ),
      );
    });
  }
}
