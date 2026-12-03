import 'dart:async';

import 'package:shared_preferences/shared_preferences.dart';

/// Artworks whose original lives on this device and that another member of
/// the family put in the trash (or removed with their child), not yet seen by
/// the parent of this device.
///
/// The local trash keeps them 30 days before erasing the original, the only
/// full-quality copy: the parent must know, while a restore is still
/// possible.
class RemoteTrashNotice {
  /// How many artworks went to the trash since the notice was last cleared.
  final int count;

  /// When the first of them went to the trash: the earliest one is erased
  /// 30 days after it.
  final DateTime since;

  const RemoteTrashNotice({required this.count, required this.since});
}

/// Keeps the [RemoteTrashNotice] of this device across launches, so a
/// synchronization that ran in the background still reaches the parent.
class RemoteTrashNoticeStore {
  RemoteTrashNoticeStore({Future<SharedPreferences> Function()? preferences})
    : _preferences = preferences ?? SharedPreferences.getInstance;

  static const _countKey = 'remote_trash_notice_count';
  static const _sinceKey = 'remote_trash_notice_since';

  final Future<SharedPreferences> Function() _preferences;

  static final _changes = StreamController<void>.broadcast();

  /// Fires after every [add] and [clear], in any store of the app.
  static Stream<void> get changes => _changes.stream;

  Future<RemoteTrashNotice?> read() async {
    final prefs = await _preferences();
    final count = prefs.getInt(_countKey) ?? 0;
    final since = DateTime.tryParse(prefs.getString(_sinceKey) ?? '');
    if (count <= 0 || since == null) return null;
    return RemoteTrashNotice(count: count, since: since);
  }

  /// Adds [count] artworks trashed at [at] to the notice.
  Future<void> add(int count, DateTime at) async {
    if (count <= 0) return;
    final prefs = await _preferences();
    final current = await read();
    await prefs.setInt(_countKey, (current?.count ?? 0) + count);
    await prefs.setString(
      _sinceKey,
      (current?.since ?? at).toUtc().toIso8601String(),
    );
    _changes.add(null);
  }

  /// The parent has seen it.
  Future<void> clear() async {
    final prefs = await _preferences();
    await prefs.remove(_countKey);
    await prefs.remove(_sinceKey);
    _changes.add(null);
  }
}
