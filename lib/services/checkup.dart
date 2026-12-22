import '../models/vault_document.dart';
import 'password_strength.dart';

/// What is wrong with the saved passwords, worked out on the phone.
final class Checkup {
  Checkup._({
    required this.checked,
    required this.weak,
    required this.reused,
    required this.leaked,
    required this.neverChecked,
  });

  /// Entries with a password, weakest first.
  final List<Entry> checked;
  final List<Entry> weak;

  /// Groups of entries that share one password.
  final List<List<Entry>> reused;
  final List<Entry> leaked;

  /// Entries whose current password was never looked up in known leaks.
  final int neverChecked;

  factory Checkup.of(Iterable<Entry> entries) {
    final checked = entries.where((entry) => entry.hasPassword).toList()
      ..sort((a, b) => a.strength.compareTo(b.strength));
    final groups = <String, List<Entry>>{};
    for (final entry in checked) {
      (groups[entry.fingerprint] ??= []).add(entry);
    }
    return Checkup._(
      checked: checked,
      weak: [
        for (final entry in checked)
          if (PasswordStrength.of(entry.strength) == Strength.weak) entry,
      ],
      reused: [
        for (final group in groups.values)
          if (group.length > 1) group,
      ],
      leaked: [
        for (final entry in checked)
          if ((entry.leaks ?? 0) > 0) entry,
      ],
      neverChecked: checked.where((entry) => entry.leaks == null).length,
    );
  }

  late final Set<String> _reusedIds = {
    for (final group in reused)
      for (final entry in group) entry.id,
  };

  bool isReused(Entry entry) => _reusedIds.contains(entry.id);

  /// Entries with at least one problem.
  late final int needingAttention = {
    ..._reusedIds,
    for (final entry in weak) entry.id,
    for (final entry in leaked) entry.id,
  }.length;
}
