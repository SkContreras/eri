/// A property of the build, never a user preference or a runtime check for a
/// Windows package identity. The portable Store test build follows it too.
const isStoreEdition = bool.fromEnvironment('ERI_MICROSOFT_STORE');

const serviceTermsUrl = 'https://skcontreras.github.io/eri/condiciones/';
