import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/views/widgets/home/featured_hero.dart';

void main() {
  test('hero grows with available width', () {
    expect(featuredHeroHeight(600, 1080, 1), 360);
    expect(featuredHeroHeight(1280, 1080, 1),
      greaterThan(featuredHeroHeight(900, 1080, 1)));
    expect(featuredHeroHeight(1920, 1440, 1), 680);
  });
  test('short windows cap normal height and large text gets room', () {
    expect(featuredHeroHeight(1920, 720, 1), closeTo(590.4, .01));
    expect(featuredHeroHeight(900, 720, 2),
      greaterThan(featuredHeroHeight(900, 720, 1)));
  });
}
