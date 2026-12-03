# Frozen vaults of published cores

One folder per core pinned in a published build, `core-<first 12 of SHA>/`,
written by `test/release_fixtures/freeze_release_fixture.dart` with the code
of that core:

- `vault.sqlite` and `docs/`: the vault as the app leaves it on a phone
  (children, artworks with originals, derivatives and a voice, the local
  trash, a conflict value kept aside, queued operations pending, absorbed,
  in flight and failed three times, the journal cursor);
- `archive.zip`: an export made by that core;
- `remote.json`: the remote side the vault last spoke to, in the wire shapes
  of the sync contract;
- `expected.json`: what the vault and the restored archive hold;
- `manifest.json`: the SHA-256 of every other file.

`test/release_fixtures/release_fixtures_test.dart` replays every folder with
the current code: open (and migrate), synchronize, restore the frozen archive,
export and restore again. **A folder is never edited or removed.** A change
that breaks one fixes its code or its migration, not the fixture.

The release gate of a store build freezes the core it ships when its folder
is missing; commit the new folder and add it to `_published` in the test. To freeze by hand, from a checkout of the
SHA (copy the generator in if that core predates it):

```sh
ARTKIDDO_FREEZE_OUT=<dir> ARTKIDDO_FREEZE_SHA=<full sha> \
  flutter test test/release_fixtures/freeze_release_fixture.dart
```

Backfilled on 2026-12-03 for the three cores published before this rule:
`b26b452`, `ea51b76`, `57fb332`.
