/// Only public client settings belong here. The operator can point a separate
/// build at its own Eri project using --dart-define.
const partySite = String.fromEnvironment(
  'ERI_PARTY_SITE',
  defaultValue: 'https://eri-watch-party.vercel.app',
);
const partyProject = String.fromEnvironment(
  'ERI_PARTY_PROJECT',
  defaultValue: '',
);
const partyPublicKey = String.fromEnvironment(
  'ERI_PARTY_PUBLIC_KEY',
  defaultValue: '',
);
const partyOnline = partyProject != '' && partyPublicKey != '';
