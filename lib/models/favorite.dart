import 'package:isar/isar.dart';
import 'package:jiruhub/models/extension.dart';

part 'favorite.g.dart';

@collection
class Favorite {
  Id id = Isar.autoIncrement;
  @Index(composite: [CompositeIndex('url')])
  late String package;
  late String url;
  @Enumerated(EnumType.name)
  @Index(composite: [CompositeIndex('date')])
  late ExtensionType type;
  late String title;
  String? cover;
  @Index()
  DateTime date = DateTime.now();
}
