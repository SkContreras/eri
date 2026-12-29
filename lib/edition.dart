/// A property of the build, never a user preference or a runtime check for a
/// Windows package identity. The portable Store test build follows it too.
const isStoreEdition = bool.fromEnvironment('ERI_MICROSOFT_STORE');

const serviceTermsUrl = 'https://skcontreras.github.io/eri/condiciones/';

/// Set by the Android product flavor. Mobile and desktop retain their own UI.
const isTvEdition = String.fromEnvironment('FLUTTER_APP_FLAVOR') == 'tv';
