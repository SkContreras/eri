import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/services/detail_release_presentation.dart';
import 'package:jiruhub/models/extension.dart';
import 'package:jiruhub/utils/anime_synopsis.dart';
import 'package:jiruhub/utils/catalog_labels.dart';

void main() {
  test(
    'Catalog labels translate known genres without changing source keys',
    () {
      const names = ['Action', 'Sci-Fi', 'Slice of Life', 'Acción', 'Otro'];
      expect(
        CatalogLabels.genres(names, true),
        'Acción, Ciencia ficción, Vida cotidiana, Otro',
      );
      expect(CatalogLabels.genres(names, false), names.join(', '));
      expect(CatalogLabels.status('Returning Series', true), 'En emisión');
      expect(CatalogLabels.status('Sin datos', true), 'Sin datos');
    },
  );
  test(
    'cleans HTML, encoded breaks and entities while preserving paragraphs',
    () {
      expect(
        AnimeSynopsis.clean(
          'A &amp; B<br><br>Segundo <i>párrafo</i>&lt;br /&gt;Final<script>hide()</script>',
        ),
        'A & B\n\nSegundo párrafo\nFinal',
      );
      expect(AnimeSynopsis.clean('1 < 2 y 3 > 2'), '1 < 2 y 3 > 2');
      expect(AnimeSynopsis.clean(' A <BR/> B ', singleLine: true), 'A B');
      expect(AnimeSynopsis.clean(null), isEmpty);
    },
  );
  test('prefers Spanish but retains the sole available description', () {
    const a = 'The girl lives with her new family.';
    const b = 'La chica vive con su nueva familia.';
    expect(AnimeSynopsis.select([a, b], spanish: true), b);
    expect(AnimeSynopsis.select([a, b], spanish: false), a);
    expect(AnimeSynopsis.select([null, a], spanish: true), a);
    final detail = ExtensionDetail(title: 'Example', desc: a);
    expect(
      DetailReleasePresentation.resolve(
        detail: detail,
        spanish: true,
        sourceDescriptions: [b],
      ).overview,
      b,
    );
  });
}
