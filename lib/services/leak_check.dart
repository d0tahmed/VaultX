import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// The check could not be completed. Never report this as "not leaked".
final class LeakCheckFailed implements Exception {
  const LeakCheckFailed();
}

/// Looks passwords up in Have I Been Pwned without revealing them.
///
/// Only the first five characters of the password's SHA-1 hash leave the
/// phone. The service answers with every known hash that starts the same way,
/// padded with fake ones so that even the size of the reply says nothing, and
/// the comparison happens here.
final class LeakCheck {
  LeakCheck([HttpClient? client])
    : _client = (client ?? HttpClient())
        ..connectionTimeout = const Duration(seconds: 8)
        ..userAgent = 'VaultX';

  static const String host = 'api.pwnedpasswords.com';
  final HttpClient _client;

  /// Returns how many times [password] appears in known leaks.
  Future<int> count(Uint8List password) async {
    final digest = sha1.convert(password).toString().toUpperCase();
    final String body;
    try {
      final request = await _client.getUrl(
        Uri.https(host, '/range/${digest.substring(0, 5)}'),
      );
      request.followRedirects = false;
      request.headers.set('Add-Padding', 'true');
      final response = await request.close().timeout(
        const Duration(seconds: 12),
      );
      if (response.statusCode != HttpStatus.ok) throw const LeakCheckFailed();
      body = await response
          .transform(utf8.decoder)
          .join()
          .timeout(const Duration(seconds: 12));
    } on LeakCheckFailed {
      rethrow;
    } on Exception {
      throw const LeakCheckFailed();
    }
    return countIn(body, digest.substring(5));
  }

  static int countIn(String body, String suffix) {
    for (final line in const LineSplitter().convert(body)) {
      final split = line.indexOf(':');
      if (split > 0 && line.substring(0, split) == suffix) {
        return int.tryParse(line.substring(split + 1).trim()) ?? 0;
      }
    }
    return 0;
  }

  void close() => _client.close(force: true);
}
