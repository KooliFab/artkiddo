// Release fixtures: freezes the vault of a published core version, so that every later
// version proves it still opens, synchronizes and restores it without loss
// (`release_fixtures_test.dart`).
//
// Run with the code of the version being published, never edited afterwards:
//
//   ARTKIDDO_FREEZE_OUT=<dir> ARTKIDDO_FREEZE_SHA=<core sha> \
//     flutter test test/release_fixtures/freeze_release_fixture.dart
//
// It writes `<dir>/core-<sha 12>/`: `vault.sqlite` and `docs/` (the vault as
// the app leaves it on the phone), `archive.zip` (an export made by this
// version), `remote.json` (the remote side the vault last spoke to, in the
// wire shapes of the sync contract) and `expected.json` (what the vault and
// the archive hold, read back by this version).
//
// This file only uses what every published core has (the repositories, the
// archive, the engine and the test harness of `test/unit/sync/`), so it can
// be copied into a worktree of an older SHA to backfill its fixture.
import 'dart:convert';
import 'dart:io';

import 'package:artkiddo_core/artkiddo_core.dart';
import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart' show OrderingTerm, driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../unit/sync/operation_sync_test.dart' show FakeProtocolBackend, Node;
import '../unit/sync/sync_engine_test.dart' show makeTestImage;

/// Bumped only when the layout of a fixture folder changes; the test reads
/// every format it has ever written.
const kReleaseFixtureFormat = 1;

void main() {
  final out = Platform.environment['ARTKIDDO_FREEZE_OUT'];
  final sha = Platform.environment['ARTKIDDO_FREEZE_SHA'];

  setUpAll(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = true);

  test(
    'freeze the vault of this release',
    () async {
      final target = Directory(p.join(out!, 'core-${sha!.substring(0, 12)}'));
      if (target.existsSync()) {
        fail('${target.path} exists: a fixture is never rewritten');
      }
      await freezeReleaseFixture(target, sha: sha);
    },
    skip: out == null || sha == null
        ? 'set ARTKIDDO_FREEZE_OUT and ARTKIDDO_FREEZE_SHA'
        : false,
  );
}

Future<void> freezeReleaseFixture(
  Directory target, {
  required String sha,
}) async {
  final backend = FakeProtocolBackend();
  final node = await Node.create(backend);
  final scratch = await Directory.systemTemp.createTemp('artkiddo_freeze_');
  try {
    // Three children sent and acknowledged; the journal cursor is stored.
    final lea = await node.newChild('Léa');
    final tom = await node.newChild('Tom');
    final zoe = await node.newChild('Zoé');
    await node.sync();

    // Another member adds a child and renames Léa while this phone renames
    // her too: a conflict whose losing value is kept.
    backend.remoteCreate(SyncEntityType.child, _distant, {
      'name': 'Distant',
      'birthDate': '2018-05-01',
    });
    backend.remoteEdit(SyncEntityType.child, lea, 'name', 'Léa (papa)');
    await node.children.update(
      id: lea,
      name: 'Léa (maman)',
      birthDate: DateTime(2019, 3, 1),
    );
    await node.sync();

    // Artworks waiting for their media (the cloud composition uploads them):
    // with a story, a drawing date and a voice; a story edited twice before
    // any send; one in the local trash.
    final audio = File(p.join(scratch.path, 'voice.m4a'))
      ..writeAsBytesSync(List<int>.generate(2048, (i) => i % 251));
    final dragon = await _artwork(
      node,
      lea,
      seed: 1,
      story: 'Un dragon',
      drawnAt: DateTime(2025, 12, 24),
      audio: audio,
    );
    final boat = await _artwork(node, tom, seed: 2);
    await node.artworks.updateStory(id: boat, story: 'Un bateau');
    await node.artworks.updateStory(id: boat, story: 'Un grand bateau');
    final trashed = await _artwork(node, lea, seed: 3, story: 'Brouillon');
    await node.artworks.delete(trashed);
    expect({dragon, boat, trashed}, hasLength(3));

    // Tom renamed: the remote side applies it, the answer is lost and the
    // network drops before the journal is read: the operation stays in
    // flight with its patch, its echo still unread.
    await node.children.update(
      id: tom,
      name: 'Tom R.',
      birthDate: DateTime(2019, 3, 1),
    );
    backend
      ..loseNextResponse = true
      ..failNextPull = const SocketException('offline');
    try {
      await node.sync();
    } on SocketException {
      // The run ends on the network error, as on the phone.
    }

    // Zoé renamed with the network down: three failed attempts.
    await node.children.update(
      id: zoe,
      name: 'Zoé L.',
      birthDate: DateTime(2019, 3, 1),
    );
    final zoeOp = (await node.ops(zoe)).last;
    for (var attempt = 0; attempt < 3; attempt++) {
      await node.outbox.markFailed(zoeOp.seq, error: 'network');
    }

    // The vault as the phone keeps it.
    target.createSync(recursive: true);
    await node.db.customStatement('VACUUM INTO ?', [
      p.join(target.path, 'vault.sqlite'),
    ]);
    _copyTree(
      Directory(p.join(node.root.path, 'docs')),
      Directory(p.join(target.path, 'docs')),
    );

    // An archive made by this version, and what it restores.
    final export = await VaultArchiveExporter(
      node.db,
      node.vault,
      appVersion: 'core-$sha',
      temporaryDirectoryProvider: () async => scratch,
      availableSpace: (_) async => null,
    ).exportArchive();
    export.archive.copySync(p.join(target.path, 'archive.zip'));
    final restored = await Node.create(FakeProtocolBackend());
    try {
      await VaultArchiveImporter(
        restored.db,
        restored.vault,
        temporaryDirectoryProvider: () async => scratch,
      ).importArchive(File(p.join(target.path, 'archive.zip')));
      final expected = {
        'format': kReleaseFixtureFormat,
        'core': sha,
        'frozenAt': DateTime.now().toUtc().toIso8601String(),
        'familyId': node.familyId,
        'vault': await vaultView(node.db, node.vault),
        'queue': await queueView(node.db),
        'replaced': await replacedView(node.db),
        'cursor': (await VaultMetaRepository(
          node.db,
        ).getChangeCursor())?.toJson(),
        'archive': {
          'children': export.childCount,
          'artworks': export.artworkCount,
          'restored': await vaultView(restored.db, restored.vault),
        },
      };
      _writeJson(File(p.join(target.path, 'expected.json')), expected);
    } finally {
      await restored.close();
    }
    _writeJson(File(p.join(target.path, 'remote.json')), remoteView(backend));
    // Written last: the test refuses a fixture edited after it was frozen.
    _writeJson(
      File(p.join(target.path, kFixtureManifest)),
      fixtureFileHashes(target),
    );
  } finally {
    await node.close();
    if (scratch.existsSync()) scratch.deleteSync(recursive: true);
  }
}

const _distant = '0f600000-0000-4000-8000-000000000001';

Future<String> _artwork(
  Node node,
  String childId, {
  required int seed,
  String? story,
  DateTime? drawnAt,
  File? audio,
}) async {
  final source = await makeTestImage(node.root, 'src_$seed.jpg', seed: seed);
  final result = await node.artworks.create(
    childId: childId,
    sourceImageFile: source,
    addedAt: DateTime.utc(2026, 1, seed),
    drawnAt: drawnAt,
    story: story,
    sourceAudioFile: audio,
    audioDurationMs: audio == null ? null : 1500,
  );
  return (result as ActionSuccess<String>).value;
}

/// What the parent sees of a vault, files by content: children and artworks
/// (trash included) with their values and the SHA-256 of each file. Paths
/// are left out, since an import may lay files out differently.
Future<Map<String, Object?>> vaultView(AppDatabase db, LocalVault vault) async {
  Future<String?> hash(String? relative) async {
    if (relative == null) return null;
    final file = await vault.resolveFile(relative);
    if (!await file.exists()) return 'missing';
    return sha256.convert(await file.readAsBytes()).toString();
  }

  final children = await (db.select(
    db.childrenTable,
  )..orderBy([(t) => OrderingTerm.asc(t.id)])).get();
  final artworks = await (db.select(
    db.artworksTable,
  )..orderBy([(t) => OrderingTerm.asc(t.id)])).get();
  return {
    'children': {
      for (final c in children)
        c.id: {
          'name': c.name,
          'birthDate': syncDateValue(c.birthDate),
          'trashed': c.deletedAt != null,
        },
    },
    'artworks': {
      for (final a in artworks)
        a.id: {
          'childId': a.childId,
          'addedAt': a.addedAt.toUtc().toIso8601String(),
          'drawnAt': a.drawnAt == null ? null : syncDateValue(a.drawnAt!),
          'story': a.story,
          'trashed': a.deletedAt != null,
          'original': await hash(a.relativeImagePath),
          'audio': await hash(a.relativeAudioPath),
          'audioDurationMs': a.audioDurationMs,
        },
    },
  };
}

/// The queue: each operation by id, with its state.
Future<List<Map<String, Object?>>> queueView(AppDatabase db) async {
  final rows = await (db.select(
    db.syncOutboxTable,
  )..orderBy([(t) => OrderingTerm.asc(t.seq)])).get();
  return [
    for (final r in rows)
      {
        'opId': r.opId,
        'entity': r.entity,
        'entityId': r.entityId,
        'op': r.op,
        'state': r.state,
        'attempts': r.attempts,
        'patch': r.patchJson == null ? null : jsonDecode(r.patchJson!),
      },
  ];
}

/// The values that lost a conflict and are kept.
Future<List<Map<String, Object?>>> replacedView(AppDatabase db) async {
  final rows = await db.select(db.replacedValuesTable).get();
  final view = [
    for (final r in rows)
      {
        'entityId': r.entityId,
        'field': r.field,
        'value': jsonDecode(r.valueJson),
        'source': r.source,
      },
  ];
  view.sort((a, b) => jsonEncode(a).compareTo(jsonEncode(b)));
  return view;
}

/// The remote side in the wire shapes of the sync contract.
Map<String, Object?> remoteView(FakeProtocolBackend backend) => {
  'generation': backend.generation,
  'journal': [for (final c in backend.journal) c.toJson()],
  'entities': [
    for (final e in backend.entities.values)
      {
        'type': e.type.name,
        'id': e.id,
        'lifecycle': e.lifecycle,
        'values': e.values,
        'revisions': e.revisions,
        'media': [for (final m in e.media) m.toJson()],
        'unavailable': [for (final r in e.unavailable) r.toJson()],
      },
  ],
  'receipts': {
    for (final entry in backend.receipts.entries)
      entry.key: entry.value.toJson(),
  },
};

const kFixtureManifest = 'manifest.json';

/// The SHA-256 of every file of a fixture folder but its manifest.
Map<String, String> fixtureFileHashes(Directory fixture) {
  final hashes = <String, String>{};
  for (final entity in fixture.listSync(recursive: true)) {
    if (entity is! File) continue;
    final relative = p
        .relative(entity.path, from: fixture.path)
        .replaceAll(r'\\', '/');
    if (relative == kFixtureManifest || p.basename(relative) == '.DS_Store') {
      continue;
    }
    hashes[relative] = sha256.convert(entity.readAsBytesSync()).toString();
  }
  return Map.fromEntries(
    hashes.entries.toList()..sort((a, b) => a.key.compareTo(b.key)),
  );
}

void _copyTree(Directory from, Directory to) {
  for (final entity in from.listSync(recursive: true)) {
    if (entity is! File) continue;
    final target = File(
      p.join(to.path, p.relative(entity.path, from: from.path)),
    );
    target.parent.createSync(recursive: true);
    entity.copySync(target.path);
  }
}

void _writeJson(File file, Object? json) => file.writeAsStringSync(
  '${const JsonEncoder.withIndent('  ').convert(json)}\n',
);
