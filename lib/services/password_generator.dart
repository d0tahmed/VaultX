import '../crypto/sodium_context.dart';

/// What a generated password may contain.
final class PasswordRecipe {
  const PasswordRecipe({
    this.length = 20,
    this.capitals = true,
    this.digits = true,
    this.symbols = true,
    this.easyToRead = false,
  });

  static const int minLength = 8;
  static const int maxLength = 64;

  final int length;
  final bool capitals;
  final bool digits;
  final bool symbols;

  /// Leaves out characters that look alike on paper: 0 O o, 1 l I and friends.
  final bool easyToRead;

  PasswordRecipe copyWith({
    int? length,
    bool? capitals,
    bool? digits,
    bool? symbols,
    bool? easyToRead,
  }) => PasswordRecipe(
    length: length ?? this.length,
    capitals: capitals ?? this.capitals,
    digits: digits ?? this.digits,
    symbols: symbols ?? this.symbols,
    easyToRead: easyToRead ?? this.easyToRead,
  );

  List<String> get _sets {
    const lookalikes = '0Oo1lI|5S2Z8B';
    String trim(String set) => easyToRead
        ? set.split('').where((c) => !lookalikes.contains(c)).join()
        : set;
    return [
      trim('abcdefghijklmnopqrstuvwxyz'),
      if (capitals) trim('ABCDEFGHIJKLMNOPQRSTUVWXYZ'),
      if (digits) trim('0123456789'),
      if (symbols) trim(r'!#$%&*+-./:=?@_~'),
    ];
  }

  /// Draws a password in which every chosen set appears at least once.
  ///
  /// Whole candidates are redrawn until they qualify. Forcing one character of
  /// each set into place instead would make some passwords likelier than others.
  String generate() {
    final random = SodiumContext.instance.sodium.randombytes;
    final sets = _sets;
    final alphabet = sets.join();
    while (true) {
      final candidate = [
        for (var i = 0; i < length; i++)
          alphabet[random.uniform(alphabet.length)],
      ].join();
      if (sets.every((set) => candidate.split('').any(set.contains))) {
        return candidate;
      }
    }
  }
}
