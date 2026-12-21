String tvLinkProblem(String? key, {bool es = true}) {
  String t(String a, String b) => es ? a : b;
  return switch (key) {
    'invalid' => t(
      'Escribe los 12 caracteres del código de la TV.',
      'Enter all 12 characters shown on the TV.',
    ),
    'expired' => t(
      'El código caducó. Genera otro en la TV.',
      'This code expired. Get a new code on the TV.',
    ),
    'cancelled' => t('Se canceló la vinculación.', 'Linking was cancelled.'),
    'not_found' => t(
      'No encontré esa TV. Revisa el código y deja abierta la pantalla de inicio de sesión en la TV.',
      'TV not found. Check the code and keep the sign-in screen open on your TV.',
    ),
    'different_account' => t(
      'La cuenta no coincide. Vuelve a empezar y elige en el navegador la misma cuenta que usas en Eri en tu PC.',
      'Accounts do not match. Start again and choose the account you use in Eri on your PC.',
    ),
    'secure_storage' => t(
      'La TV no pudo guardar la sesión de forma segura. Reinicia Eri e inténtalo de nuevo.',
      'The TV could not save your session securely. Restart Eri and try again.',
    ),
    'browser' => t(
      'No se pudo abrir el navegador de la PC.',
      'Could not open the browser on your PC.',
    ),
    'login_listener' || 'busy' => t(
      'Ya hay otra sesión o un inicio de sesión en curso. Reabre la pantalla de cuenta.',
      'Already signed in or signing in. Reopen the account screen.',
    ),
    'provider' => t(
      'Este proveedor no está disponible. Prueba con otra cuenta.',
      'That provider is unavailable. Try a different account.',
    ),
    'login' => t(
      'La autorización ya no es válida. Inicia sesión de nuevo.',
      'Authorization is no longer valid. Please sign in again.',
    ),
    'unconfirmed' => t(
      'La confirmación no llegó. Comprueba en la TV si ya se inició la sesión.',
      'Confirmation did not arrive. Check whether your TV signed in.',
    ),
    'slow' => t(
      'Demasiados intentos. Espera un minuto y vuelve a intentarlo.',
      'Too many attempts. Wait a minute and try again.',
    ),
    _ => t(
      'Se perdió la conexión. Comprueba que la TV y la PC tengan internet y vuelve a intentarlo.',
      'Connection lost. Check that both devices are online and try again.',
    ),
  };
}
