import 'package:jiruhub/utils/jiruhub_storage.dart';
import '../accounts/account_library.dart';
import '../profiles/community.dart';
import 'medal_book.dart';
import 'medal_sync.dart';

/// Opt-in per local device and OAuth owner, separate from the legacy vault.
/// An anonymous or mismatched profile can only use the local collection.
class MedalAccount {
  static final shared = MedalAccount();
  final sync = MedalSync(
    Community.shared.accountMedals,
    local: MedalBook.shared,
  );
  bool _started = false;
  String _slot(String owner) => 'eri.medals.enabled.$owner';

  void start() {
    if (_started) return;
    _started = true;
    Community.shared.addListener(_bind);
    AccountLibrary.shared.addListener(_bind);
    _bind();
  }

  void _bind() {
    if (!_started) return;
    final community = Community.shared;
    final settings = JiruHubStorage.settings;
    final owner = community.accountId;
    final bound = settings.get(AccountLibrary.ownerKey);
    final matches =
        owner != null &&
        !AccountLibrary.shared.mismatch &&
        (bound == null || owner == bound);
    sync.bind(
      matches ? owner : null,
      allowed: matches && settings.get(_slot(owner)) == true,
      card: matches && community.linked,
    );
  }

  Future<void> setEnabled(String owner, bool value) async {
    if (!_started ||
        owner != sync.owner ||
        owner != Community.shared.accountId) {
      return;
    }
    await JiruHubStorage.settings.put(_slot(owner), value);
    _bind();
  }

  void stop() {
    _started = false;
    Community.shared.removeListener(_bind);
    AccountLibrary.shared.removeListener(_bind);
    sync.bind(null, allowed: false, card: false);
  }
}
