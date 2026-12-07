import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/data/services/featured_session.dart';
import 'package:jiruhub/models/featured.dart';

Featured item(int id) => Featured(title: 'Anime $id', overview: '',
  meta: const [], backdrop: '', reason: '', match: null, anilistId: id);

void main() {
  final now = DateTime.utc(2026,12,6);
  test('same profile restores collection and selected identity', () {
    final session = FeaturedSession();
    final items = [item(1), item(2), item(3)];
    session.remember('profile', items, now);
    session.select('profile', items[1]);
    final restored = session.restore('profile', now.add(const Duration(minutes:5)))!;
    expect(session.indexFor('profile', restored), 1);
    expect(session.indexFor('profile', [item(2),item(1)]), 0);
    expect(session.restore('other', now), isNull);
    expect(session.restore('profile', now.add(const Duration(minutes:30))), isNull);
  });
  test('revocation clears cached collection and selection', () {
    final session = FeaturedSession();
    final items = [item(1), item(2)];
    session.remember('profile', items, now);
    session.select('profile', items[1]);
    session.clear();
    expect(session.restore('profile', now), isNull);
    expect(session.indexFor('profile', items), 0);
  });
}
