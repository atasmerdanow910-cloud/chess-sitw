import 'package:material_ui/material_ui.dart';

import '../app_scope.dart';
import '../features/profile/login_screen.dart';
import 'api_errors.dart';

/// Asks a guest to sign in for something that needs an account, with a "Sign in" button.
void askToSignIn(BuildContext context, String message) {
  final navigator = Navigator.of(context);
  context.showMessage(
    message,
    actionLabel: context.l10n.signIn,
    onAction: () => navigator.push(MaterialPageRoute<void>(builder: (_) => const LoginScreen())),
  );
}

/// The heart on tiles and on the product page. With a server, saving needs an account; the heart
/// changes at once and changes back with a message if the server refuses.
Future<void> toggleFavorite(BuildContext context, String productId) async {
  final l = context.l10n;
  final favorites = context.app.favorites;
  if (favorites.needsSignIn) {
    askToSignIn(context, l.signInForFavorites);
    return;
  }
  try {
    await favorites.toggle(productId);
  } catch (e) {
    if (context.mounted) context.showMessage(errorText(l, e));
  }
}
