import 'dart:async';

/// One writer of the whole vault at a time: a synchronization run, an archive
/// export or an archive import.
///
/// An export started during a synchronization waits for the run to finish,
/// so the archive describes one coherent state of the vault (a child and its
/// artworks, rows and their files). A run triggered during an export or an
/// import waits for it in turn.
///
/// There is one lock per database ([of]), so every component that holds the
/// same [Object] (the `AppDatabase`) shares it without any wiring. The lock
/// is reentrant inside the zone of its own [run]: a composition that wraps
/// the core engine's run in its own can take it again.
class VaultActivityLock {
  VaultActivityLock();

  static final Expando<VaultActivityLock> _locks = Expando('VaultActivityLock');

  /// The lock of the vault [database] belongs to.
  static VaultActivityLock of(Object database) =>
      _locks[database] ??= VaultActivityLock();

  Future<void> _tail = Future.value();
  int _holders = 0;

  /// True while a [run] is active or waiting.
  bool get isBusy => _holders > 0;

  bool get _heldHere => identical(Zone.current[this], true);

  /// Runs [action] alone. Calls [onWaiting] once, before waiting, when
  /// another activity holds the lock.
  Future<T> run<T>(Future<T> Function() action, {void Function()? onWaiting}) {
    if (_heldHere) return action();
    if (isBusy) onWaiting?.call();
    _holders++;
    final previous = _tail;
    final done = Completer<void>();
    _tail = done.future;
    return () async {
      try {
        await previous;
        return await runZoned(action, zoneValues: {this: true});
      } finally {
        _holders--;
        done.complete();
      }
    }();
  }
}
