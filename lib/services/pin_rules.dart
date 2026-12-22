/// What VaultX accepts as a PIN.
abstract final class PinRules {
  static const int minLength = 6;
  static const int maxLength = 12;

  /// Says why [pin] is a poor choice, or null if it is fine.
  ///
  /// Eight tries are few, but the PINs people pick most often are fewer still,
  /// so those are turned away.
  static String? problemWith(String pin) {
    if (pin.length < minLength) return 'Use at least $minLength digits.';
    final digits = pin.codeUnits;
    final steps = {
      for (var i = 1; i < digits.length; i++) digits[i] - digits[i - 1],
    };
    if (steps.length == 1) {
      return steps.single == 0
          ? 'One digit repeated is the first thing anyone tries.'
          : 'Digits in a row are the first thing anyone tries.';
    }
    for (final width in [2, 3, 4]) {
      if (pin.length % width == 0 &&
          pin == pin.substring(0, width) * (pin.length ~/ width)) {
        return 'A short pattern repeated is easy to guess.';
      }
    }
    if (_common.contains(pin)) return 'That is one of the most used PINs.';
    return null;
  }

  static const Set<String> _common = {
    '112233', '123321', '102030', '147258', '159753', '123654', '789456', //
    '456123', '654123', '147852', '258456', '142536', '789123', '520131',
    '11223344', '12344321', '14725836', '147258369', '159357', '010203',
  };
}
