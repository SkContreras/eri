import 'package:isar/isar.dart';

part 'storage_revision.g.dart';

/// Committed with the reference remap. Hive can lag one commit after a crash.
@collection
class StorageRevision {
  Id id = 1;
  int version = 2;
}
