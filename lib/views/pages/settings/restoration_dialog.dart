import 'package:flutter/material.dart';
import 'package:jiruhub/edition.dart';
import 'package:jiruhub/services/media/restoration_settings.dart';

class RestorationDialog extends StatefulWidget {
  const RestorationDialog({
    super.key,
    required this.initial,
    required this.spanish,
  });
  final RestorationSettings initial;
  final bool spanish;

  @override
  State<RestorationDialog> createState() => _RestorationDialogState();
}

class _RestorationDialogState extends State<RestorationDialog> {
  late Map<String, Object> values = widget.initial.toMap();

  String t(String es, String en) => widget.spanish ? es : en;
  void change(String field, Object value) =>
      setState(() => values[field] = value);
  String label(RestorationControl key) => switch (key) {
    RestorationControl.deblock => t('Reducción de bloques', 'Deblocking'),
    RestorationControl.chroma => t('Ruido cromático', 'Chroma denoising'),
    RestorationControl.antiAlias => t(
      'Suavizado de diagonales',
      'Diagonal antialiasing',
    ),
    RestorationControl.cas => t('Nitidez CAS', 'CAS sharpness'),
    RestorationControl.black => t('Nivel de negro', 'Black level'),
    RestorationControl.temperature => t(
      'Balance de blancos · frío a cálido',
      'White balance · cool to warm',
    ),
    RestorationControl.vibrance => t('Intensidad de color', 'Vibrance'),
    RestorationControl.gamma => 'Gamma',
    RestorationControl.contrast => t('Contraste', 'Contrast'),
  };

  Widget heading(String text) => Padding(
    padding: const EdgeInsets.only(top: 16, bottom: 8),
    child: Text(text, style: Theme.of(context).textTheme.titleSmall),
  );

  Widget toggle(String field, String title, [String? help]) => SwitchListTile(
    key: ValueKey('restoration-$field'),
    contentPadding: EdgeInsets.zero,
    title: Text(title),
    subtitle: help == null ? null : Text(help),
    value: values[field] == true,
    onChanged: (v) => change(field, v),
  );

  Widget select<T extends Object>(
    String field,
    String title,
    Map<T, String> choices,
  ) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: InputDecorator(
      decoration: InputDecoration(
        labelText: title,
        border: const OutlineInputBorder(),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<T>(
          key: ValueKey('restoration-$field'),
          value: values[field] as T,
          isExpanded: true,
          isDense: true,
          items: [
            for (final row in choices.entries)
              DropdownMenuItem(
                value: row.key,
                child: Text(row.value, overflow: TextOverflow.ellipsis),
              ),
          ],
          onChanged: (v) {
            if (v != null) change(field, v);
          },
        ),
      ),
    ),
  );

  Widget adjust(RestorationControl key) {
    final value = values[key.name] as int;
    return Column(
      children: [
        Row(
          children: [
            Expanded(child: Text(label(key))),
            Text('${value > 0 && key.min < 0 ? '+' : ''}$value%'),
          ],
        ),
        Slider(
          key: ValueKey('restoration-${key.name}'),
          min: key.min.toDouble(),
          max: key.max.toDouble(),
          divisions: key.max - key.min,
          label: '$value%',
          value: value.toDouble(),
          onChanged: (v) => change(key.name, v.round()),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(t('Restauración de vídeo', 'Video restoration')),
    scrollable: true,
    content: SizedBox(
      width: 460,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            t(
              'Elige el perfil en Anime4K. Los cambios se aplican al abrir el próximo episodio.',
              'Choose a profile in Anime4K. Changes apply when opening the next episode.',
            ),
          ),
          toggle(
            'render4K',
            t('Renderizar hasta 4K', 'Render up to 4K'),
            t(
              'Con el escalado activo, procesa hasta 3840 × 2160 y ajusta la imagen a tu pantalla, incluso en 1080p. Consume más GPU. Si pierde fluidez, Eri reduce la resolución.',
              'With upscaling enabled, process up to 3840 × 2160 and fit the result to your screen, even at 1080p. Uses more GPU power. Eri lowers the resolution if playback slows.',
            ),
          ),
          if (!isStoreEdition) ...[
            heading(t('Remaster IA', 'AI remaster')),
            select('remasterMode', t('Modalidad', 'Mode'), {
              RemasterMode.performance.name: t('Rendimiento', 'Performance'),
              RemasterMode.balanced.name: t('Equilibrado', 'Balanced'),
              RemasterMode.quality.name: t('Máxima calidad', 'Maximum quality'),
            }),
            Text(switch (values['remasterMode']) {
              'performance' => t(
                'IA 2× sobre una imagen reducida. Prioriza la fluidez y conserva el detalle del original.',
                '2× AI on a reduced image. Prioritizes smooth playback and retains detail from the original.',
              ),
              'quality' => t(
                'Usa la fuente completa. Hasta 4× con vídeos de hasta 480p y 2× hasta 720p. Mayor consumo de GPU.',
                'Full source. Up to 4× for videos up to 480p and 2× up to 720p. Higher GPU load.',
              ),
              _ => t(
                'IA 2× con más detalle. El reproductor completa el escalado hasta la resolución elegida.',
                '2× AI with more detail. The player completes scaling to the selected resolution.',
              ),
            }, style: Theme.of(context).textTheme.bodySmall),
            select('model', t('Modelo local', 'Local model'), {
              RemasterModel.auto.name: t('Automático', 'Automatic'),
              RemasterModel.cugan.name: 'Real-CUGAN',
              RemasterModel.animeVideoV3.name: 'Real-ESRGAN · XS 2× / V3 4×',
            }),
            Text(
              t(
                  'En Rendimiento y Equilibrado, Automático usa Real-ESRGAN XS. En Máxima calidad puede elegir Real-CUGAN si detecta ruido. Si falta el modelo o pierde fluidez, Eri vuelve a Anime4K.',
                  'Automatic uses Real-ESRGAN XS in Performance and Balanced. Maximum quality may select Real-CUGAN for noisy sources. If the model is missing or too slow, Eri falls back to Anime4K.',
              ),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
          heading(t('Personalizado', 'Custom')),
          select(
            'maxScale',
            t('Ampliación neuronal máxima', 'Maximum neural scale'),
            {
              1: t('Sin ampliación', 'No upscaling'),
              2: '2×',
              4: t('4× hasta 480p', '4× up to 480p'),
            },
          ),
          toggle(
            'automatic',
            t('Analizar la imagen', 'Analyze image'),
            t(
              'Ajusta el color sobre tus valores y elige la CNN según el ruido. Desactívalo para un control manual.',
              'Adjusts color relative to your values and selects the CNN by noise. Disable for manual control.',
            ),
          ),
          toggle('restore', t('Restaurar líneas', 'Restore line art')),
          toggle('clamp', t('Reducir halos', 'Limit bright halos')),
          toggle('deband', t('Suavizar degradados', 'Debanding')),
          toggle(
            'temporal',
            t('Limpieza temporal', 'Temporal denoising'),
            t(
              'Compara cinco fotogramas. Puede añadir latencia y requiere decodificación con copia.',
              'Compares five frames. Can add latency and requires copy-back decoding.',
            ),
          ),
          heading(t('Limpieza y nitidez', 'Cleanup and sharpness')),
          for (final key in RestorationControl.values.where((k) => k.min == 0))
            adjust(key),
          heading(t('Color SDR', 'SDR color')),
          select('matrix', t('Matriz de color', 'Color matrix'), {
            ColorCorrection.original.name: t(
              'Conservar original',
              'Keep original',
            ),
            ColorCorrection.sdToHd.name: 'BT.601 → BT.709',
            ColorCorrection.hdToSd.name: 'BT.709 → BT.601',
          }),
          for (final key in RestorationControl.values.where((k) => k.min < 0))
            adjust(key),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () =>
            setState(() => values = const RestorationSettings().toMap()),
        child: Text(t('Restablecer', 'Reset')),
      ),
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(t('Cancelar', 'Cancel')),
      ),
      FilledButton(
        onPressed: () =>
            Navigator.pop(context, RestorationSettings.fromSetting(values)),
        child: Text(t('Guardar', 'Save')),
      ),
    ],
  );
}
