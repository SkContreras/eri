/// Public client configuration. Never embed a service credential here.
/// Override all three defines together for an independent deployment.
const partySite = String.fromEnvironment(
  'ERI_PARTY_SITE',
  defaultValue: 'https://eri-watch-party.vercel.app',
);
const partyProject = String.fromEnvironment(
  'ERI_PARTY_PROJECT',
  defaultValue: 'dowlhrdalbgfyjymtbmn',
);
const partyPublicKey = String.fromEnvironment(
  'ERI_PARTY_PUBLIC_KEY',
  defaultValue: 'sb_publishable_NwGy-AvRCXQPomXd6j3yrw_5oAo5Owb',
);
const partyOnline = partyProject != '' && partyPublicKey != '';
