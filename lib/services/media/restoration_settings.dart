/// Shader controls are persisted as bounded integers. No profile can provide
/// GLSL text, a command, a path or an arbitrary filter expression.
enum RestorationControl {
  deblock(0, 100, 50),
  chroma(0, 100, 40),
  antiAlias(0, 100, 25),
  cas(0, 60, 25),
  black(-8, 8, 0),
  temperature(-10, 10, 0),
  vibrance(-25, 40, 0),
  gamma(-20, 20, 0),
  contrast(-15, 15, 0);

  const RestorationControl(this.min, this.max, this.initial);
  final int min;
  final int max;
  final int initial;

  int parse(Object? value) => value is int ? value.clamp(min, max) : initial;
}

enum ColorCorrection { original, sdToHd, hdToSd }

enum RemasterMode { performance, balanced, quality }

// Keep the existing family preference. The XS 2x network is selected by
// the live policy only, never by the independent file exporter.
enum RemasterModel { auto, cugan, animeVideoV3, animeVideoV2 }

class RestorationSettings {
  const RestorationSettings() : _values = const {};
  RestorationSettings.fromSetting(Object? value)
    : _values = value is Map ? Map.unmodifiable(value) : const {};

  final Map<Object?, Object?> _values;
  int operator [](RestorationControl key) => key.parse(_values[key.name]);
  bool get automatic => _values['automatic'] != false;
  bool get clamp => _values['clamp'] != false;
  bool get restore => _values['restore'] != false;
  bool get deband => _values['deband'] != false;
  bool get temporal => _values['temporal'] == true;
  bool get render4K => _values['render4K'] == true;
  RemasterMode get remasterMode => RemasterMode.values.firstWhere(
    (mode) => mode.name == _values['remasterMode'],
    orElse: () => RemasterMode.balanced,
  );
  int get maxScale => switch (_values['maxScale']) {
    1 => 1,
    2 => 2,
    _ => 4,
  };
  ColorCorrection get matrix => ColorCorrection.values.firstWhere(
    (m) => m.name == _values['matrix'],
    orElse: () => ColorCorrection.original,
  );
  RemasterModel get model => RemasterModel.values.firstWhere(
    (m) => m != RemasterModel.animeVideoV2 && m.name == _values['model'],
    orElse: () => RemasterModel.auto,
  );

  Map<String, Object> toMap() => {
    for (final key in RestorationControl.values) key.name: this[key],
    'automatic': automatic,
    'maxScale': maxScale,
    'restore': restore,
    'clamp': clamp,
    'deband': deband,
    'temporal': temporal,
    'render4K': render4K,
    'matrix': matrix.name,
    'model': model.name,
    'remasterMode': remasterMode.name,
  };
}

/// Value equality matters. A periodic performance check must never replace
/// shader files or rebuild a filter graph just because a map was reallocated.
typedef RestorationPass = ({
  int deblock,
  int chroma,
  int antiAlias,
  int cas,
  int black,
  int temperature,
  int vibrance,
  int gamma,
  int contrast,
  ColorCorrection matrix,
  bool temporal,
  RemasterModel? model,
  RemasterMode? mode,
});

extension RestorationShader on RestorationPass {
  bool get color =>
      black != 0 ||
      temperature != 0 ||
      vibrance != 0 ||
      gamma != 0 ||
      contrast != 0 ||
      matrix != ColorCorrection.original;

  Map<String, String> constants(String file) {
    String ratio(int percent) => (percent / 100).toStringAsFixed(3);
    return switch (file) {
      'Eri_Color.glsl' => {
        'BLACK': ratio(black),
        'TEMPERATURE': ratio(temperature),
        'VIBRANCE': ratio(vibrance),
        'GAMMA': ratio(100 + gamma),
        'CONTRAST': ratio(100 + contrast),
        'MATRIX': matrix.index.toString(),
      },
      'Eri_Clean.glsl' => {'DEBLOCK': ratio(deblock), 'CHROMA': ratio(chroma)},
      'Eri_AA.glsl' => {'AA': ratio(antiAlias)},
      'CAS.glsl' => {'CAS': ratio(cas)},
      _ => const {},
    };
  }
}

String configureShader(String source, Map<String, String> constants) {
  for (final entry in constants.entries) {
    final line = '#define ERI_${entry.key} ';
    final pattern = RegExp(
      '^${RegExp.escape(line)}[^\\r\\n]+',
      multiLine: true,
    );
    if (!pattern.hasMatch(source)) throw FormatException('Missing $line');
    source = source.replaceFirst(pattern, '$line${entry.value}');
  }
  return source;
}
