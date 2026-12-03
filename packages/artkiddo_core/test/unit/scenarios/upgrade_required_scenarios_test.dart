// V-02: the service has moved to a protocol this version cannot read,
// or no longer serves this version at all. The app stops, says "update the
// app", and loses nothing: no journal page is half applied, the cursor does
// not move past what it did not read, and the queue waits intact.
@Tags(['data-safety'])
library;

import 'package:artkiddo_core/artkiddo_core.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';

import 'scenario_harness.dart';

void main() {
  late World world;
  late ScenarioBackend backend;

  setUpAll(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = true);

  setUp(() {
    world = World();
    backend = world.backend;
  });

  tearDown(() => world.dispose());

  test('V-02 a journal page this version cannot read: nothing is applied, '
      'the edits still go out, the update reads the page again', () async {
    final a = await world.device();
    final b = await world.device();
    final lea = await a.newChild('Léa');
    await world.settle([a, b]);

    final tom = await b.newChild('Tom');
    await world.settle([b]);
    await a.children.update(
      id: lea,
      name: 'Léa B.',
      birthDate: DateTime(2019, 3, 1),
    );
    final before = await a.childrenView();

    backend.pullOutage = SyncUpgradeRequiredException('unknown key: album');
    await a.releaseBackoff();
    final summary = await a.sync();

    expect(summary.lastError, isA<UpgradeRequiredFailure>());
    expect(await a.ops(lea), isEmpty, reason: 'the push went out first');
    expect(backend.child(lea).values['name'], 'Léa B.');
    expect(await a.childrenView(), before, reason: 'nothing of the page');
    expect(await a.childRow(tom), isNull);

    // The updated app reads from where the old one stopped.
    backend.pullOutage = null;
    await world.settle([a, b]);
    expect(await a.childRow(tom), isNotNull, reason: 'no change skipped');
    expect(await a.childrenView(), await b.childrenView());
  });

  test('V-02 the service no longer serves this version: the queue waits '
      'intact and goes out after the update', () async {
    final a = await world.device();
    final lea = await a.newChild('Léa');
    final tom = await a.newChild('Tom');

    world.goDown(SyncUpgradeRequiredException('UPGRADE_REQUIRED'));
    for (var run = 0; run < 12; run++) {
      await a.releaseBackoff();
      final summary = await a.sync();
      expect(summary.lastError, isA<UpgradeRequiredFailure>());
      expect(summary.pushFailed, 1, reason: 'one refusal stops the run');
    }
    expect(await a.ops(lea), isNotEmpty);
    expect(await a.ops(tom), isNotEmpty);

    world.recover();
    await world.settle([a]);
    expect(await a.ops(lea), isEmpty);
    expect(await a.ops(tom), isEmpty);
    expect(backend.state().keys, containsAll([contains(lea), contains(tom)]));
  });
}
