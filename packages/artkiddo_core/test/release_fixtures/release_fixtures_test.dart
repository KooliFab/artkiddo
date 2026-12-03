// Release fixtures: every vault frozen from a published core
// (`test/fixtures/releases/core-<sha>/`, written by
// `freeze_release_fixture.dart`) must still open, synchronize and restore
// with the current code, without losing a value, a file or a queued
// operation. A fixture is never edited: a version that breaks one fixes its
// code or its migration, not the fixture.
@Tags(['data-safety'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:artkiddo_core/artkiddo_core.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../unit/scenarios/scenario_harness.dart';
import '../unit/sync/operation_sync_test.dart' show Node, ServerEntity;
import 'freeze_release_fixture.dart';

final _releases = Directory(p.join('test', 'fixtures', 'releases'));

/// Cores published before fixtures existed, backfilled on 2026-12-03. A
/// release adds its own folder; none may disappear.
const _published = ['b26b45208ec7', 'ea51b76a280d', '57fb33273ceb'];

void main() {
  setUpAll(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = true);

  final fixtures = _releases.existsSync()
      ? (_releases
            .listSync()
            .whereType<Directory>()
            .where((d) => File(p.join(d.path, 'expected.json')).existsSync())
            .toList()
          ..sort((a, b) => a.path.compareTo(b.path)))
      : <Directory>[];

  test('every published core has its frozen vault', () {
    final names = {for (final d in fixtures) p.basename(d.path)};
    for (final sha in _published) {
      expect(names, contains('core-$sha'));
    }
  });

  for (final fixture in fixtures) {
    group(p.basename(fixture.path), () {
      late Map<String, Object?> expected;
      late ScenarioBackend backend;
      late Node node;
      final extra = <Node>[];

      setUp(() async {
        expected =
            jsonDecode(
                  File(
                    p.join(fixture.path, 'expected.json'),
                  ).readAsStringSync(),
                )
                as Map<String, Object?>;
        backend = _remote(
          jsonDecode(
                File(p.join(fixture.path, 'remote.json')).readAsStringSync(),
              )
              as Map<String, Object?>,
        );
        node = await _open(fixture, backend);
        node.familyId = expected['familyId']! as String;
      });

      tearDown(() async {
        await node.close();
        for (final other in extra) {
          await other.close();
        }
        extra.clear();
      });

      test('the fixture is as it was frozen', () {
        final manifest =
            jsonDecode(
                  File(
                    p.join(fixture.path, kFixtureManifest),
                  ).readAsStringSync(),
                )
                as Map<String, Object?>;
        expect(fixtureFileHashes(fixture), manifest);
      });

      test('opens with this version: every value, file, queued operation, '
          'kept value and the cursor are there', () async {
        expect(await vaultView(node.db, node.vault), expected['vault']);
        expect(await queueView(node.db), expected['queue']);
        expect(await replacedView(node.db), expected['replaced']);
        expect(
          (await VaultMetaRepository(node.db).getChangeCursor())?.toJson(),
          expected['cursor'],
        );
        await node.expectNoDanglingReference();
      });

      test('synchronizes: each queued operation goes out once, the in-flight '
          'one is a replay, nothing is lost', () async {
        final queue = (expected['queue']! as List).cast<Map<String, Object?>>();
        final before = expected['vault']! as Map<String, Object?>;

        for (var run = 0; run < 6; run++) {
          await node.releaseBackoff();
          final summary = await node.sync();
          expect(summary.lastError, isNull, reason: 'run $run');
          if (summary.pushSucceeded == 0 &&
              summary.pulledChildren == 0 &&
              summary.pulledArtworks == 0) {
            break;
          }
        }

        // Children went out; artworks wait for the media the cloud
        // composition uploads, under the same operations.
        final left = await queueView(node.db);
        expect(left.where((op) => op['entity'] == 'child'), isEmpty);
        expect(
          [for (final op in left) op['opId']],
          [
            for (final op in queue)
              if (op['entity'] == 'artwork') op['opId'],
          ],
        );
        for (final op in queue.where((op) => op['entity'] == 'child')) {
          expect(backend.received, contains(op['opId']));
          expect(
            backend.journal.where((c) => c.opId == op['opId']).length,
            lessThanOrEqualTo(1),
            reason: '${op['opId']} applied once',
          );
        }

        final after = await vaultView(node.db, node.vault);
        expect(after['children'], before['children']);
        final children = after['children']! as Map<String, Object?>;
        for (final MapEntry(:key, :value) in children.entries) {
          final local = value! as Map<String, Object?>;
          final remote = backend.child(key);
          expect(remote.values['name'], local['name'], reason: key);
          expect(remote.values['birthDate'], local['birthDate'], reason: key);
        }
        // Artworks outside the trash are untouched, files included (the
        // trash may expire on its own clock).
        final artworks = after['artworks']! as Map<String, Object?>;
        (before['artworks']! as Map<String, Object?>).forEach((id, value) {
          if ((value! as Map)['trashed'] == true) return;
          expect(artworks[id], value, reason: id);
        });
        await node.expectNoDanglingReference();
      });

      test(
        'the frozen archive restores an empty vault as it did when frozen',
        () async {
          final restored = await _empty(extra);
          final tmp = await Directory.systemTemp.createTemp(
            'artkiddo_fixture_',
          );
          await VaultArchiveImporter(
            restored.db,
            restored.vault,
            temporaryDirectoryProvider: () async => tmp,
          ).importArchive(File(p.join(fixture.path, 'archive.zip')));
          await tmp.delete(recursive: true);

          final archive = expected['archive']! as Map<String, Object?>;
          expect(
            await vaultView(restored.db, restored.vault),
            archive['restored'],
          );
        },
      );

      test('an archive made by this version restores the same vault', () async {
        final tmp = await Directory.systemTemp.createTemp('artkiddo_fixture_');
        final export = await VaultArchiveExporter(
          node.db,
          node.vault,
          appVersion: 'release-fixture',
          temporaryDirectoryProvider: () async => tmp,
          availableSpace: (_) async => null,
        ).exportArchive();
        final archive = expected['archive']! as Map<String, Object?>;
        expect(export.missing, isEmpty);
        expect(export.childCount, archive['children']);
        expect(export.artworkCount, archive['artworks']);

        final restored = await _empty(extra);
        await VaultArchiveImporter(
          restored.db,
          restored.vault,
          temporaryDirectoryProvider: () async => tmp,
        ).importArchive(export.archive);
        await tmp.delete(recursive: true);
        expect(
          await vaultView(restored.db, restored.vault),
          archive['restored'],
        );
      });
    });
  }
}

/// A node whose database and files are a copy of [fixture].
Future<Node> _open(Directory fixture, ScenarioBackend backend) async {
  final node = await Node.create(backend);
  await node.db.close();
  File(
    p.join(fixture.path, 'vault.sqlite'),
  ).copySync(p.join(node.root.path, 'test.sqlite'));
  final docs = Directory(p.join(fixture.path, 'docs'));
  for (final entity in docs.listSync(recursive: true)) {
    if (entity is! File) continue;
    final target = File(
      p.join(node.root.path, 'docs', p.relative(entity.path, from: docs.path)),
    );
    target.parent.createSync(recursive: true);
    entity.copySync(target.path);
  }
  await node.restart();
  return node;
}

Future<Node> _empty(List<Node> extra) async {
  final node = await Node.create(ScenarioBackend());
  extra.add(node);
  return node;
}

/// The remote side the vault last spoke to, rebuilt from its wire shapes.
ScenarioBackend _remote(Map<String, Object?> json) {
  final backend = ScenarioBackend()..generation = json['generation']! as int;
  for (final raw in (json['entities']! as List).cast<Map<String, Object?>>()) {
    final entity = ServerEntity(
      SyncEntityType.values.byName(raw['type']! as String),
      raw['id']! as String,
    )..lifecycle = raw['lifecycle']! as String;
    entity.values.addAll((raw['values']! as Map).cast<String, Object?>());
    entity.revisions.addAll((raw['revisions']! as Map).cast<String, int>());
    entity.media.addAll([
      for (final m in raw['media']! as List) MediaDescriptor.fromJson(m),
    ]);
    entity.unavailable.addAll([
      for (final r in raw['unavailable']! as List) MediaRef.fromJson(r),
    ]);
    backend.entities['${entity.type.name}/${entity.id}'] = entity;
  }
  backend.journal.addAll([
    for (final c in json['journal']! as List) SyncChange.fromJson(c),
  ]);
  (json['receipts']! as Map).forEach((opId, receipt) {
    backend.receipts[opId as String] = MutationReceipt.fromJson(receipt);
  });
  return backend;
}
