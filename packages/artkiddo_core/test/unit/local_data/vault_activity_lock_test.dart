@Tags(['data-safety'])
library;

import 'dart:async';

import 'package:artkiddo_core/artkiddo_core.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('VaultActivityLock', () {
    test('one lock per database object', () {
      final a = Object();
      final b = Object();
      expect(VaultActivityLock.of(a), same(VaultActivityLock.of(a)));
      expect(VaultActivityLock.of(a), isNot(same(VaultActivityLock.of(b))));
    });

    test('an export started during a sync waits for its end', () async {
      final lock = VaultActivityLock();
      final events = <String>[];
      final syncGate = Completer<void>();
      final sync = lock.run(() async {
        events.add('sync start');
        await syncGate.future;
        events.add('sync end');
      });
      var waited = false;
      final export = lock.run(() async {
        events.add('export');
      }, onWaiting: () => waited = true);
      await Future<void>.delayed(Duration.zero);
      expect(waited, isTrue);
      expect(events, ['sync start']);
      syncGate.complete();
      await Future.wait([sync, export]);
      expect(events, ['sync start', 'sync end', 'export']);
      expect(lock.isBusy, isFalse);
    });

    test('a free lock does not report waiting', () async {
      final lock = VaultActivityLock();
      var waited = false;
      await lock.run(() async {}, onWaiting: () => waited = true);
      expect(waited, isFalse);
    });

    test('reentrant inside its own run (composition around the core '
        'engine)', () async {
      final lock = VaultActivityLock();
      final value = await lock
          .run(() => lock.run(() async => 42))
          .timeout(const Duration(seconds: 1));
      expect(value, 42);
    });

    test('a failing activity releases the lock', () async {
      final lock = VaultActivityLock();
      await expectLater(
        lock.run<void>(() async => throw StateError('boom')),
        throwsStateError,
      );
      expect(await lock.run(() async => 'next'), 'next');
    });
  });
}
