import 'package:flutter_test/flutter_test.dart';
import 'package:vaultx/crypto/crypto_errors.dart';
import 'package:vaultx/crypto/recovery_code.dart';

import '_support.dart';

void main() {
  setUpAll(initCrypto);

  test('has seven groups of four and survives being typed back', () {
    for (var i = 0; i < 50; i++) {
      final code = RecoveryCode.generate();
      expect(code.groups, hasLength(7));
      expect(code.groups.every((g) => g.length == 4), isTrue);
      final typed = code.formatted.toLowerCase().replaceAll('-', ' ');
      expect(RecoveryCode.parse(typed).formatted, code.formatted);
    }
  });

  test('accepts look-alike letters', () {
    late RecoveryCode code;
    do {
      code = RecoveryCode.generate();
    } while (!code.formatted.contains('0') || !code.formatted.contains('1'));
    final misread = code.formatted.replaceAll('0', 'O').replaceFirst('1', 'l');
    expect(RecoveryCode.parse(misread).formatted, code.formatted);
  });

  test('catches typos', () {
    final code = RecoveryCode.generate().formatted;
    var caught = 0;
    for (var i = 0; i < code.length; i++) {
      if (code[i] == '-') continue;
      final wrong = code.replaceRange(i, i + 1, code[i] == '7' ? '8' : '7');
      try {
        RecoveryCode.parse(wrong);
      } on MalformedEnvelope {
        caught++;
      }
    }
    expect(caught, greaterThanOrEqualTo(27));
    expect(() => RecoveryCode.parse('1234'), throwsA(isA<MalformedEnvelope>()));
  });

  test('the same code always gives the same key pair', () {
    final code = RecoveryCode.generate();
    final a = code.keyPair(), b = RecoveryCode.parse(code.formatted).keyPair();
    expect(a.publicKey, b.publicKey);
    a.dispose();
    b.dispose();
  });
}
