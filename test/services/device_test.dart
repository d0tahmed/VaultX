import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaultx/crypto/attempt_gate.dart';
import 'package:vaultx/crypto/pin_lock.dart';
import 'package:vaultx/platform/device.dart';

import '../crypto/_support.dart';
import '_support.dart';

/// Answers the channel the way Android does: through the real codec, and in
/// memory that Dart may read but not change.
final class NativeSide {
  final InMemoryAttemptGate keys = InMemoryAttemptGate();
  final Map<String, Object? Function(Map<Object?, Object?> arguments)> also =
      {};
  static const _codec = StandardMethodCodec();

  void attach() =>
      _messenger.setMockMessageHandler('vaultx/device', (message) async {
        final call = _codec.decodeMethodCall(message);
        final arguments = call.arguments as Map<Object?, Object?>? ?? const {};
        ByteData reply;
        try {
          reply = _codec.encodeSuccessEnvelope(await _answer(call, arguments));
        } on AttemptKeySpent {
          reply = _codec.encodeErrorEnvelope(code: 'spent');
        }
        return reply.asUnmodifiableView();
      });

  void detach() => _messenger.setMockMessageHandler('vaultx/device', null);

  Future<Object?> _answer(
    MethodCall call,
    Map<Object?, Object?> arguments,
  ) async {
    Uint8List bytes(String name) =>
        Uint8List.fromList(arguments[name]! as Uint8List);
    switch (call.method) {
      case 'gate.strength':
        return GateStrength.hardware.name;
      case 'gate.provision':
        await keys.provision(arguments['alias']! as String, bytes('key'));
        return null;
      case 'gate.spend':
        return keys.spend(
          arguments['alias']! as String,
          bytes('message'),
          arguments['rounds']! as int,
        );
      case 'gate.destroy':
        await keys.destroy(arguments['alias']! as String);
        return null;
      case 'gate.aliases':
        return keys.aliases();
      case final method:
        return also[method]!(arguments);
    }
  }

  static TestDefaultBinaryMessenger get _messenger =>
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(initCrypto);

  late NativeSide native;
  final device = Device();
  setUp(() => native = NativeSide()..attach());
  tearDown(() => native.detach());

  void wipe(Uint8List bytes) => bytes.fillRange(0, bytes.length, 0);

  test('a vault opens and refuses across the channel', () async {
    final bench = await Bench.open(keystore: device);
    addTearDown(bench.close);
    (await bench.create()).dispose();

    await expectLater(
      bench.service.unlock(secretOf('000000')),
      throwsA(isA<WrongSecret>().having((e) => e.attemptsLeft, 'left', 2)),
    );
    final session = await bench.service.unlock(secretOf('482913'));
    expect(session.isOpen, isTrue);
    session.dispose();
    expect((await bench.service.lockState()).attemptsLeft, 3);
  });

  test('the biometric key arrives whole, first time and later', () async {
    final key = Uint8List.fromList(List.generate(32, (i) => i));
    native.also['biometric.enrol'] = (_) => {
      'key': key,
      'wrapped': Uint8List(48),
      'iv': Uint8List(12),
    };
    native.also['biometric.unlock'] = (_) => key;

    final enrolled = await device.enrolBiometrics();
    final unlocked = await device.unlockBiometrics(
      enrolled.wrapped,
      enrolled.iv,
    );
    addTearDown(enrolled.key.dispose);
    addTearDown(unlocked.dispose);
    expect(enrolled.key.extractBytes(), key);
    expect(unlocked.extractBytes(), key);
  });

  test('everything received can be overwritten after use', () async {
    final pieces = [
      Uint8List.fromList([1, 2, 3]),
      Uint8List(0),
    ];
    native.also['stream.open'] = (_) => 1;
    native.also['stream.read'] = (_) => pieces.removeAt(0);
    native.also['stream.close'] = (_) => null;
    native.also['camera.shoot'] = (_) => Uint8List.fromList([4, 5]);
    native.also['media.pick'] = (_) => [
      {
        'uri': 'content://a',
        'mime': 'image/jpeg',
        'thumbnail': Uint8List.fromList([6]),
      },
    ];

    wipe(await device.read('content://a').single);
    wipe((await device.takePhoto())!);
    wipe((await device.pickMedia()).single.thumbnail!);
  });
}
