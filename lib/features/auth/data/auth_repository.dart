import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/config/env.dart';
import '../../../core/errors/app_failure.dart';

class AuthRepository {
  AuthRepository(this._client, {String? authRedirectUrl})
    : _authRedirectUrl = authRedirectUrl ?? Env.authRedirectUrl;

  final SupabaseClient _client;
  final String _authRedirectUrl;

  User? get currentUser => _client.auth.currentUser;
  Session? get currentSession => _client.auth.currentSession;
  Stream<AuthState> get authState => _client.auth.onAuthStateChange;

  Future<User> signIn({required String email, required String password}) async {
    try {
      final response = await _client.auth.signInWithPassword(
        email: email.trim(),
        password: password,
      );
      if (response.user == null) {
        throw const AuthFailure(
          'No pudimos iniciar sesión. Verifica tus datos.',
        );
      }
      return response.user!;
    } on AppFailure {
      rethrow;
    } on AuthException catch (e) {
      throw AuthFailure(_friendlyAuthMessage(e));
    } catch (_) {
      throw const NetworkFailure('No se pudo conectar. Revisa tu conexión.');
    }
  }

  Future<User?> signUp({
    required String email,
    required String password,
    required String displayName,
  }) async {
    try {
      final response = await _client.auth.signUp(
        email: email.trim(),
        password: password,
        emailRedirectTo: _authRedirectUrl,
        data: {'display_name': displayName.trim()},
      );
      return response.user;
    } on AuthException catch (e) {
      throw AuthFailure(_friendlyAuthMessage(e));
    } catch (_) {
      throw const NetworkFailure(
        'No se pudo crear la cuenta. Revisa tu conexión.',
      );
    }
  }

  Future<void> signOut() async {
    try {
      await _client.auth.signOut();
    } catch (_) {
      // Cerrar sesión localmente nunca debe bloquear al usuario.
    }
  }

  Future<void> resetPassword(String email) async {
    try {
      await _client.auth.resetPasswordForEmail(
        email.trim(),
        redirectTo: _authRedirectUrl,
      );
    } on AuthException catch (e) {
      throw AuthFailure(_friendlyAuthMessage(e));
    } catch (_) {
      throw const NetworkFailure();
    }
  }

  Future<void> updatePassword(String newPassword) async {
    try {
      await _client.auth.updateUser(UserAttributes(password: newPassword));
    } on AuthException catch (e) {
      throw AuthFailure(_friendlyAuthMessage(e));
    }
  }

  /// Google OAuth requiere: habilitar el proveedor en Supabase Auth y registrar
  /// las URLs de callback por plataforma. No se activa sin ENABLE_GOOGLE_OAUTH.
  Future<Uri> googleAuthorizationUrl() async {
    final response = await _client.auth.getOAuthSignInUrl(
      provider: OAuthProvider.google,
    );
    return Uri.parse(response.url);
  }

  String _friendlyAuthMessage(AuthException error) {
    // El código es más fiable que el texto: el mismo 429 puede ser un límite
    // de envío de correos o un límite de solicitudes. Confundirlos hacía que
    // un fallo de registro pareciera un bloqueo de inicio de sesión.
    switch (error.code) {
      case 'over_email_send_rate_limit':
        return 'No se pudo enviar el correo. Espera unos minutos antes de '
            'intentarlo de nuevo.';
      case 'over_request_rate_limit':
        return 'Demasiadas solicitudes. Espera un momento antes de '
            'intentarlo de nuevo.';
      case 'invalid_credentials':
        return 'Correo o contraseña incorrectos.';
    }

    final message = error.message;
    final lower = message.toLowerCase();
    if (lower.contains('invalid login') || lower.contains('credentials')) {
      return 'Correo o contraseña incorrectos.';
    }
    if (lower.contains('already registered') ||
        lower.contains('already exists')) {
      return 'Ya existe una cuenta con ese correo.';
    }
    if (lower.contains('password should be')) {
      return 'La contraseña debe tener al menos 6 caracteres.';
    }
    if (lower.contains('email not confirmed')) {
      return 'Confirma tu correo antes de continuar.';
    }
    if (lower.contains('email rate limit')) {
      return 'No se pudo enviar el correo. Espera unos minutos antes de '
          'intentarlo de nuevo.';
    }
    if (lower.contains('rate limit')) {
      return 'Demasiadas solicitudes. Espera un momento antes de '
          'intentarlo de nuevo.';
    }
    return message;
  }
}
