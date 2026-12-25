import 'package:flutter/foundation.dart';

/// Masks sensitive tokens, API keys, credentials, and email addresses from
/// error strings and stack traces before logging or displaying to users.
class BodockErrorSanitizer {
  BodockErrorSanitizer._();

  static final RegExp _querySecretPattern = RegExp(
    r'''(\b(?:auth|key|api[_-]?key|apiKey|client[_-]?secret|clientSecret|session[_-]?token|sessionToken|id[_-]?token|idToken|refresh[_-]?token|refreshToken|access[_-]?token|accessToken|oauth[_-]?token|oauthToken|firebase[_-]?token|firebaseToken|custom[_-]?token|customToken|auth[_-]?token|authToken|csrf[_-]?token|csrfToken|private[_-]?key|privateKey|code[_-]?verifier|codeVerifier|token|password|secret)=)([^&#;\s,"'\)\}]+)''',
    caseSensitive: false,
  );

  static final RegExp _urlEncodedSecretPattern = RegExp(
    r'''(\b(?:auth|key|api[_-]?key|apiKey|client[_-]?secret|clientSecret|session[_-]?token|sessionToken|id[_-]?token|idToken|refresh[_-]?token|refreshToken|access[_-]?token|accessToken|oauth[_-]?token|oauthToken|firebase[_-]?token|firebaseToken|custom[_-]?token|customToken|auth[_-]?token|authToken|csrf[_-]?token|csrfToken|private[_-]?key|privateKey|code[_-]?verifier|codeVerifier|token|password|secret)%3D)((?:(?!%26)[^&\s"'\)\}])+)''',
    caseSensitive: false,
  );

  static final RegExp _mapSecretPattern = RegExp(
    r'''(\b(?:idToken|id_token|refreshToken|refresh_token|accessToken|access_token|oauthToken|oauth_token|firebaseToken|firebase_token|customToken|custom_token|authToken|auth_token|csrfToken|csrf_token|sessionToken|session_token|clientSecret|client_secret|privateKey|private_key|codeVerifier|code_verifier|apiKey|api_key|password|secret)\s*:\s*)(?!\*\*\*)([^\s,}\]"']+)''',
    caseSensitive: false,
  );

  static final RegExp _jwtPattern = RegExp(
    r'\beyJ[A-Za-z0-9_-]{8,}\.eyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\b',
  );

  static final RegExp _googleApiKeyPattern = RegExp(
    r'\bAIza[0-9A-Za-z_-]{35}\b',
  );

  static final RegExp _googleOAuthTokenPattern = RegExp(
    r'(?:\bya29\.[A-Za-z0-9._-]{16,}|1//[A-Za-z0-9._-]{16,})',
  );

  static final RegExp _bearerPattern = RegExp(
    r'(\b(?:Bearer|Basic|Token|Digest)\s+)([A-Za-z0-9\-._~+/]+=*)',
    caseSensitive: false,
  );

  static final RegExp _cookieHeaderPattern = RegExp(
    r'(\b(?:set-cookie|cookie)\s*:\s*)((?:(?!;\s*(?:[A-Za-z0-9_-]+\s*:|\S+\?))[^\r\n])+)',
    caseSensitive: false,
  );

  static final RegExp _headerSecretPattern = RegExp(
    r'(\b(?:x-api-key|x-goog-api-key|x-auth-token|proxy-authorization|authorization)\s*:\s*)(?!Bearer\b|Basic\b|Token\b|Digest\b)([^\s,;\r\n"\x27\)\}]+)',
    caseSensitive: false,
  );

  static final RegExp _urlCredentialsPattern = RegExp(
    r'(\b(?:https?|wss?|ftps?|postgres(?:ql)?|mysql|redis|mongodb(?:\+srv)?|amqp|ldap)://)([^/\s?#]+:[^/\s?#]+)@',
    caseSensitive: false,
  );

  static final RegExp _jsonSecretPattern = RegExp(
    r'("(?:idToken|id_token|refreshToken|refresh_token|accessToken|access_token|oauthToken|oauth_token|firebaseToken|firebase_token|customToken|custom_token|authToken|auth_token|csrfToken|csrf_token|sessionToken|session_token|clientSecret|client_secret|privateKey|private_key|codeVerifier|code_verifier|x-api-key|x-goog-api-key|x-auth-token|proxy-authorization|set-cookie|cookie|authorization|password|apiKey|api_key|secret)"\s*:\s*")((?:\\.|[^"\\])+)(")',
    caseSensitive: false,
  );

  static final RegExp _emailPattern = RegExp(
    r'\b[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}\b',
  );

  /// Returns a sanitized string with tokens, keys, passwords, URL credentials,
  /// and emails replaced with redaction placeholders.
  static const int _maxSanitizeInputLength = 16384;

  static String sanitize(Object? value) {
    if (value == null) return '';
    var text = value.toString();
    final wasTruncated = text.length > _maxSanitizeInputLength;
    if (wasTruncated) {
      // Retain a 256-char lookahead overlap so secrets straddling the 16 KiB
      // boundary are still matched and redacted before the final truncation.
      var overlapEnd = text.length < _maxSanitizeInputLength + 256
          ? text.length
          : _maxSanitizeInputLength + 256;
      if (overlapEnd > 0 && overlapEnd < text.length) {
        final cu = text.codeUnitAt(overlapEnd - 1);
        if (cu >= 0xD800 && cu <= 0xDBFF) overlapEnd -= 1;
      }
      text = text.substring(0, overlapEnd);
    }
    text = text.replaceAllMapped(_urlCredentialsPattern, (m) => '${m[1]}***@');
    text = text.replaceAllMapped(_querySecretPattern, (m) => '${m[1]}***');
    text = text.replaceAllMapped(_urlEncodedSecretPattern, (m) => '${m[1]}***');
    text = text.replaceAllMapped(_bearerPattern, (m) => '${m[1]}***');
    text = text.replaceAllMapped(_cookieHeaderPattern, (m) => '${m[1]}***');
    text = text.replaceAllMapped(_headerSecretPattern, (m) => '${m[1]}***');
    text = text.replaceAllMapped(
      _jsonSecretPattern,
      (m) => '${m[1]}***${m[3]}',
    );
    text = text.replaceAllMapped(_mapSecretPattern, (m) => '${m[1]}***');
    text = text.replaceAll(_jwtPattern, '<jwt-redacted>');
    text = text.replaceAll(_googleApiKeyPattern, '<api-key-redacted>');
    text = text.replaceAll(_googleOAuthTokenPattern, '<oauth-token-redacted>');
    text = text.replaceAll(_emailPattern, '<email>');
    if (wasTruncated) {
      var cut = text.length < _maxSanitizeInputLength
          ? text.length
          : _maxSanitizeInputLength;
      if (cut > 0 && cut < text.length) {
        final cu = text.codeUnitAt(cut - 1);
        if (cu >= 0xD800 && cu <= 0xDBFF) cut -= 1;
      }
      text = '${text.substring(0, cut)}…<truncated>';
    }
    return text;
  }
}

/// Installs global Flutter framework and platform async error handlers that
/// sanitize sensitive data before logging and prevent unhandled async crashes
/// from terminating the app.
void installBodockGlobalErrorHandlers({String appTag = 'Bo-dock'}) {
  final previousFlutterError = FlutterError.onError;
  FlutterError.onError = (FlutterErrorDetails details) {
    final safeMsg = BodockErrorSanitizer.sanitize(details.exceptionAsString());
    if (kDebugMode) {
      debugPrint('[$appTag][FlutterError] $safeMsg');
    } else {
      debugPrint('[$appTag][FlutterError] $safeMsg');
    }
    if (previousFlutterError != null && kDebugMode) {
      final safeStack = details.stack != null
          ? StackTrace.fromString(BodockErrorSanitizer.sanitize(details.stack))
          : null;
      previousFlutterError(
        FlutterErrorDetails(
          exception: safeMsg,
          stack: safeStack,
          library: details.library,
          context: details.context,
          silent: details.silent,
        ),
      );
    }
  };

  PlatformDispatcher.instance.onError = (Object error, StackTrace stack) {
    final safeError = BodockErrorSanitizer.sanitize(error);
    debugPrint('[$appTag][AsyncError] $safeError');
    return true;
  };
}
