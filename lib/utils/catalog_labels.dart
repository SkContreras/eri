/// Localize only display values. Keep provider keys, performer names and
/// filters unchanged so language changes cannot affect catalog identity.
abstract final class CatalogLabels {
  static const _genres = {
    'action': 'Acción',
    'action & adventure': 'Acción y aventura',
    'adventure': 'Aventura',
    'animation': 'Animación',
    'comedy': 'Comedia',
    'crime': 'Crimen',
    'documentary': 'Documental',
    'drama': 'Drama',
    'family': 'Familia',
    'fantasy': 'Fantasía',
    'history': 'Historia',
    'horror': 'Terror',
    'kids': 'Infantil',
    'magical girl': 'Chicas mágicas',
    'mahou shoujo': 'Chicas mágicas',
    'music': 'Música',
    'mystery': 'Misterio',
    'psychological': 'Psicológico',
    'reality': 'Telerrealidad',
    'romance': 'Romance',
    'sci-fi': 'Ciencia ficción',
    'sci-fi & fantasy': 'Ciencia ficción y fantasía',
    'science fiction': 'Ciencia ficción',
    'slice of life': 'Vida cotidiana',
    'sports': 'Deportes',
    'supernatural': 'Sobrenatural',
    'thriller': 'Suspenso',
    'war': 'Guerra',
    'war & politics': 'Guerra y política',
    'western': 'Wéstern',
  };

  static const _status = {
    'canceled': 'Cancelada',
    'cancelled': 'Cancelada',
    'ended': 'Finalizada',
    'finished': 'Finalizada',
    'in production': 'En producción',
    'not_yet_released': 'Próximamente',
    'planned': 'Planeada',
    'releasing': 'En emisión',
    'returning series': 'En emisión',
    'airing': 'En emisión',
    'hiatus': 'En pausa',
  };

  static String genre(String value, bool spanish) =>
      spanish ? _genres[value.trim().toLowerCase()] ?? value : value;

  static String status(String value, bool spanish) =>
      spanish ? _status[value.trim().toLowerCase()] ?? value : value;

  static String genres(Iterable<String> values, bool spanish) =>
      values.map((v) => genre(v, spanish)).toSet().join(', ');
}
