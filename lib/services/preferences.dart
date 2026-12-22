import 'dart:convert';
import 'dart:io';

enum Appearance { system, light, dark }

/// The few settings the lock screen needs before the vault is open.
///
/// Stored in plain text, so nothing here may weaken the vault if someone edits
/// the file. Anything that could is kept inside the encrypted document.
final class Preferences {
  Preferences._(this._file, this._values);

  final File _file;
  final Map<String, Object?> _values;

  static Future<Preferences> load(Directory root) async {
    final file = File('${root.path}/preferences.json');
    Map<String, Object?> values = {};
    try {
      final decoded = json.decode(await file.readAsString());
      if (decoded is Map) values = Map<String, Object?>.from(decoded);
    } on FileSystemException {
      // First launch.
    } on FormatException {
      // Damaged; defaults are always safe.
    }
    return Preferences._(file, values);
  }

  Appearance get appearance => Appearance.values.firstWhere(
    (value) => value.name == _values['appearance'],
    orElse: () => Appearance.system,
  );

  /// Draw the lock in 3D. Off means a still image of the same lock.
  bool get liveDial => _values['liveDial'] as bool? ?? true;

  /// Shuffle the keypad so smudges and shoulder-surfers learn nothing.
  bool get shuffleKeypad => _values['shuffleKeypad'] as bool? ?? false;

  /// Erase the vault with the last wrong PIN, instead of asking for the
  /// recovery key.
  bool get eraseWhenExhausted => _values['eraseWhenExhausted'] as bool? ?? true;

  /// Take a photo from the third wrong PIN on.
  bool get photographIntruders =>
      _values['photographIntruders'] as bool? ?? false;

  bool get refuseHazards => _values['refuseHazards'] as bool? ?? false;

  /// When the next PIN attempt is allowed: boot number and time since boot.
  ({int boot, int untilMs, int waitMs})? get cooldown {
    final value = _values['cooldown'];
    if (value is! List || value.length != 3 || value.any((e) => e is! int)) {
      return null;
    }
    return (
      boot: value[0] as int,
      untilMs: value[1] as int,
      waitMs: value[2] as int,
    );
  }

  Future<void> setAppearance(Appearance value) =>
      _set('appearance', value.name);
  Future<void> setLiveDial(bool value) => _set('liveDial', value);
  Future<void> setShuffleKeypad(bool value) => _set('shuffleKeypad', value);
  Future<void> setEraseWhenExhausted(bool value) =>
      _set('eraseWhenExhausted', value);
  Future<void> setPhotographIntruders(bool value) =>
      _set('photographIntruders', value);
  Future<void> setRefuseHazards(bool value) => _set('refuseHazards', value);
  Future<void> setCooldown(({int boot, int untilMs, int waitMs})? value) =>
      _set(
        'cooldown',
        value == null ? null : [value.boot, value.untilMs, value.waitMs],
      );

  Future<void> clear() async {
    _values.clear();
    if (await _file.exists()) await _file.delete();
  }

  Future<void> _set(String key, Object? value) async {
    if (value == null) {
      _values.remove(key);
    } else {
      _values[key] = value;
    }
    await _file.parent.create(recursive: true);
    final temp = File('${_file.path}.tmp');
    await temp.writeAsString(json.encode(_values), flush: true);
    await temp.rename(_file.path);
  }
}
