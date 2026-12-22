import 'dart:io';

import '../crypto/attempt_gate.dart';
import '../crypto/crypto_errors.dart';
import '../crypto/pin_lock.dart';
import '../platform/device.dart';
import '../services/leak_check.dart';

/// Says what went wrong and what to do about it.
String explain(Object error) => switch (error) {
  WrongSecret(:final attemptsLeft) => 'Wrong PIN. ${tries(attemptsLeft)} left.',
  AttemptsExhausted() ||
  AttemptKeysLost() => 'That PIN has stopped working. Use your recovery key.',
  AttemptGateUnavailable() =>
    'The phone\'s keystore did not answer. Restart the phone and try again.',
  BiometricLockedOut() =>
    'Too many mismatches. Unlock the phone with its own PIN, then try again.',
  BiometricFailure() => 'Fingerprint and face unlock are not available now.',
  LeakCheckFailed() =>
    'Could not reach the leak service. Passwords that were not checked are '
        'still marked as unchecked.',
  MalformedEnvelope(:final message) ||
  UnsupportedEnvelope(:final message) => message,
  KeyUnavailable() => 'The vault locked before this was done.',
  FileSystemException() =>
    'The phone could not write the file. Free up some storage and try again.',
  FormatException(:final message) => message,
  _ => 'That did not work. Try again.',
};

String tries(int count) => count == 1 ? '1 try' : '$count tries';

String clock(Duration left) {
  final seconds = (left.inMilliseconds / 1000).ceil();
  return '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
}

const List<String> _months = [
  'January', 'February', 'March', 'April', 'May', 'June', 'July', //
  'August', 'September', 'October', 'November', 'December',
];

String day(DateTime at, {DateTime? now}) {
  final today = now ?? DateTime.now();
  final days = DateTime(
    today.year,
    today.month,
    today.day,
  ).difference(DateTime(at.year, at.month, at.day)).inDays;
  return switch (days) {
    0 => 'today',
    1 => 'yesterday',
    > 1 && < 7 => '$days days ago',
    _ =>
      '${at.day} ${_months[at.month - 1]}'
          '${at.year == today.year ? '' : ' ${at.year}'}',
  };
}

String size(int bytes) {
  if (bytes < 1000) return '$bytes bytes';
  if (bytes < 1000000) return '${(bytes / 1000).round()} kB';
  if (bytes < 1000000000) return '${(bytes / 1000000).toStringAsFixed(1)} MB';
  return '${(bytes / 1000000000).toStringAsFixed(2)} GB';
}

String explainBackup(Object error) => error is AuthenticationFailure
    ? 'Wrong passphrase, or the file is damaged.'
    : explain(error);
