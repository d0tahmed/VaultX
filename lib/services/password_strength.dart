import 'dart:math' as math;

/// How a password would fare against a fast offline attack.
enum Strength { weak, fair, strong }

/// Estimates how many guesses a password would take.
///
/// Counting character classes calls `Password1!` strong. Attackers try words,
/// years, sequences and repeats first, so those are priced as the few guesses
/// they cost, and only what remains is priced per character.
abstract final class PasswordStrength {
  /// Below this many guesses (as a power of ten) a password falls quickly.
  static const double weakBelow = 8;

  /// Above this, guessing is hopeless even with the hashes in hand.
  static const double strongFrom = 14;

  static Strength of(double magnitude) => magnitude < weakBelow
      ? Strength.weak
      : magnitude < strongFrom
      ? Strength.fair
      : Strength.strong;

  /// Returns log10 of the estimated number of guesses.
  static double estimate(String password) {
    if (password.isEmpty) return 0;
    final plain = _unleet(password.toLowerCase());
    final alphabet = _alphabetSize(password);

    // cheapest[i] = lowest cost of explaining the first i characters.
    final cheapest = List<double>.filled(password.length + 1, double.infinity);
    cheapest[0] = 0;
    final perCharacter = math.log(alphabet) / math.ln10;
    for (var start = 0; start < password.length; start++) {
      void offer(int length, double cost) {
        final end = start + length;
        cheapest[end] = math.min(cheapest[end], cheapest[start] + cost);
      }

      offer(1, perCharacter);
      for (final (:length, :rank) in _wordsAt(plain, start)) {
        final cased = password.substring(start, start + length);
        final twist = cased == cased.toLowerCase() ? 0.0 : 0.6;
        offer(length, math.log(rank + 10) / math.ln10 + twist);
      }
      final repeat = _repeatAt(password, start);
      if (repeat >= 3) offer(repeat, perCharacter + 0.5);
      final sequence = _sequenceAt(password.toLowerCase(), start);
      if (sequence >= 3) offer(sequence, 1.5);
      final year = _year.matchAsPrefix(password, start);
      if (year != null) offer(4, 2);
    }
    return cheapest.last;
  }

  static final _year = RegExp('(19|20)[0-9]{2}');

  static int _alphabetSize(String password) {
    var size = 0;
    if (password.contains(RegExp('[a-z]'))) size += 26;
    if (password.contains(RegExp('[A-Z]'))) size += 26;
    if (password.contains(RegExp('[0-9]'))) size += 10;
    if (password.contains(RegExp('[^a-zA-Z0-9]'))) size += 33;
    return math.max(size, 10);
  }

  static String _unleet(String text) {
    const swaps = {
      '0': 'o', '1': 'i', '3': 'e', '4': 'a', //
      '5': 's', '7': 't', '@': 'a', r'$': 's', '!': 'i',
    };
    return text.split('').map((c) => swaps[c] ?? c).join();
  }

  static Iterable<({int length, int rank})> _wordsAt(
    String text,
    int at,
  ) sync* {
    for (var length = 3; length <= 12 && at + length <= text.length; length++) {
      final rank = _ranks[text.substring(at, at + length)];
      if (rank != null) yield (length: length, rank: rank);
    }
  }

  static int _repeatAt(String text, int at) {
    var end = at + 1;
    while (end < text.length && text[end] == text[at]) {
      end++;
    }
    return end - at;
  }

  static int _sequenceAt(String text, int at) {
    var longest = 1;
    for (final row in _rows) {
      for (final track in [row, row.split('').reversed.join()]) {
        final from = track.indexOf(text[at]);
        if (from < 0) continue;
        var length = 1;
        while (at + length < text.length &&
            from + length < track.length &&
            text[at + length] == track[from + length]) {
          length++;
        }
        longest = math.max(longest, length);
      }
    }
    return longest;
  }

  static const _rows = [
    'abcdefghijklmnopqrstuvwxyz',
    '01234567890',
    'qwertyuiop',
    'asdfghjkl',
    'zxcvbnm',
    '1qaz2wsx3edc',
  ];

  /// Words that open password lists, most common first.
  static final Map<String, int> _ranks = {
    for (final (index, word) in _common.indexed) _unleet(word): index,
  };

  static final List<String> _common =
      'password love welcome admin login monkey dragon master hello football '
              'baseball letmein sunshine princess shadow superman michael jordan '
              'charlie daniel ashley jessica jennifer thomas robert andrew joshua '
              'matthew hunter soccer hockey killer george andrea nicole summer '
              'winter spring autumn secret flower purple orange yellow silver '
              'golden diamond cookie banana cheese pepper ginger coffee computer '
              'internet google facebook amazon apple samsung windows android '
              'iloveyou lovely angel heaven forever trustno batman starwars pokemon '
              'naruto minecraft liverpool chelsea arsenal barcelona juventus ferrari '
              'mercedes porsche corvette mustang harley thunder tigger maggie buster '
              'bailey cooper sophie oliver family friend mother father sister brother '
              'january february march april june july august september october '
              'november december monday friday sunday london paris berlin tokyo '
              'america canada india pakistan karachi lahore islam allah jesus '
              'freedom liberty eagle tiger lion wolf bear snake horse chicken '
              'pass user test guest root home work bank mail phone money '
              'magic music guitar piano dance party happy lucky crazy sexy '
              'baby girl boys king queen prince star moon blue green black white '
              'red cat dog'
          .split(RegExp(r'\s+'));
}
