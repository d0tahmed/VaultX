import 'package:flutter_test/flutter_test.dart';
import 'package:vaultx/services/leak_check.dart';
import 'package:vaultx/services/password_generator.dart';
import 'package:vaultx/services/password_strength.dart';

import '../crypto/_support.dart';

void main() {
  setUpAll(initCrypto);

  Strength rate(String password) =>
      PasswordStrength.of(PasswordStrength.estimate(password));

  test('popular tricks are still weak', () {
    for (final password in [
      '', 'password', 'Password1!', 'P@ssw0rd', 'qwerty123', '12345678', //
      'aaaaaaaaaaaa', 'abcdefgh', 'Summer2024!', 'iloveyou', 'dragon99',
    ]) {
      expect(rate(password), Strength.weak, reason: password);
    }
  });

  test('random and long passwords are strong', () {
    for (final password in [
      'vK9#tQ2!pLw7xR', 'gravel otter plinth mosaic', 'x7GqLm29sTzRw4bN', //
    ]) {
      expect(rate(password), Strength.strong, reason: password);
    }
  });

  test('generated passwords follow the recipe', () {
    for (var length = 8; length <= 64; length += 7) {
      final password = PasswordRecipe(length: length).generate();
      expect(password, hasLength(length));
      expect(password, matches('[a-z]'));
      expect(password, matches('[A-Z]'));
      expect(password, matches('[0-9]'));
      expect(password, matches('[^a-zA-Z0-9]'));
    }
    final plain = const PasswordRecipe(
      length: 64,
      symbols: false,
      easyToRead: true,
    ).generate();
    expect(plain, isNot(matches('[0Oo1lI5S2Z8B]')));
    expect(plain, matches(r'^[a-zA-Z0-9]+$'));
  });

  test('the leak list is matched on the whole suffix', () {
    const body = 'AAAA:3\r\nBBBB:0\r\nCCCC:12';
    expect(LeakCheck.countIn(body, 'CCCC'), 12);
    expect(LeakCheck.countIn(body, 'BBBB'), 0);
    expect(LeakCheck.countIn(body, 'CCC'), 0);
  });
}
