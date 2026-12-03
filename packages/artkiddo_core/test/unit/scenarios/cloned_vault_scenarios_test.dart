// H-05: a vault copied by the system — a phone restored from a
// backup of another, or a phone-to-phone transfer — while the original phone
// keeps running. Both hold the same queue, so both can send their own version
// of the same operation id. The remote side refuses the second one
// (`OPERATION_ID_REUSED`): it must go out under a fresh id instead of being
// refused on every attempt, and no value may be lost.
@Tags(['data-safety'])
library;

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';

import 'scenario_harness.dart';

void main() {
  late World world;
  late ScenarioBackend backend;

  setUpAll(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = true);

  setUp(() {
    world = World();
    backend = world.backend..strictOperationIds = true;
  });

  tearDown(() => world.dispose());

  test('H-05 a cloned vault edits the operation the original already sent: '
      'nothing stays stuck, both values survive (INV-03, INV-10)', () async {
    final a = await world.device();
    final id = await a.newChild('Léa');
    await world.settle([a]);

    // Offline on the original phone: one operation waits, never sent.
    await a.children.update(
      id: id,
      name: 'Alpha',
      birthDate: DateTime(2019, 3, 1),
    );
    final queued = (await a.ops(id)).single;

    // The system copies the phone, queue included, then each phone edits.
    final b = await world.cloneOf(a);
    expect((await b.ops(id)).single.opId, queued.opId);
    await b.children.update(
      id: id,
      name: 'Bravo',
      birthDate: DateTime(2019, 3, 1),
    );
    expect((await b.ops(id)).single.opId, queued.opId, reason: 'absorbed');

    await a.releaseBackoff();
    await a.sync(); // the remote side applies the original's version
    await world.settle([b, a]);

    for (final node in [a, b]) {
      expect(await node.ops(id), isEmpty, reason: 'nothing stuck');
    }
    expect(backend.received.where((op) => op == queued.opId), isNotEmpty);
    final finalName = backend.child(id).values['name'];
    expect(await a.childrenView(), {id: '$finalName|2019-03-01'});
    expect(await b.childrenView(), await a.childrenView());

    // The value that lost is kept somewhere (INV-10).
    final kept = {
      for (final node in [a, b])
        for (final value in await node.replaced(id))
          if (value.field == 'name') value.value,
    };
    expect({finalName, ...kept}, containsAll(['Alpha', 'Bravo']));
  });
}
