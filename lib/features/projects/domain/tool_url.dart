/// Normalización y validación de enlaces de herramientas externas.
///
/// El esquema exige `url ~ '^https?://'`; aceptar `www.ejemplo.com` en el
/// formulario y enviarlo tal cual provoca una violación de check que antes se
/// mostraba como un error genérico.
class ToolUrl {
  static const int maxNameLength = 100;

  /// Devuelve la URL segura para guardar, o `null` si no es válida.
  static String? normalize(String input) {
    var value = input.trim();
    if (value.isEmpty) return null;
    if (!value.contains('://')) value = 'https://$value';
    final uri = Uri.tryParse(value);
    if (uri == null) return null;
    if (uri.scheme != 'http' && uri.scheme != 'https') return null;
    if (uri.host.isEmpty) return null;
    return uri.toString();
  }

  static String? validateName(String input) {
    final value = input.trim();
    if (value.isEmpty) return 'Escribe un nombre.';
    if (value.length > maxNameLength) {
      return 'El nombre no puede superar $maxNameLength caracteres.';
    }
    return null;
  }
}
