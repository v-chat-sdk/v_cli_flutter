import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:vf_contracts/vf_contracts.dart';
import 'package:vf_core/vf_core.dart';
import 'package:vf_storage/vf_storage.dart';

import '../cart/cart_module.dart';

/// Uses deterministic demo accounts and no physical credential channel.
final class CommerceSession extends ChangeNotifier {
  CommerceSession({
    required VfRuntime runtime,
    required VfFencedDocumentStore store,
    required String environment,
    required this.preferences,
    this._diagnostics,
  }) : _journal = VfTransactionalJournal(store: store) {
    _authority = VfSessionAuthority<String>(
      runtime: runtime,
      storeId: (appId: 'com.example.vf_commerce', environmentId: environment),
      store: store,
      credentials: VfSessionCredentialStore(store: store),
      prepare: (account, generation) async {
        if (!accounts.contains(account)) {
          throw StateError('Unknown demo account.');
        }
        final namespace = generation.id.id;
        if (_restoreNamespace case final previous?) {
          if (namespace != previous) {
            throw StateError('Demo account namespace changed.');
          }
          return;
        }
        await preferences.write(_accountPreference, {
          'account': account,
          'namespace': namespace,
        });
      },
    );
    runtime.root.own(this, dispose: (_) => close());
  }

  static const accounts = ['demo-a', 'demo-b'];
  static const _accountPreference = 'commerce.session';
  late final VfSessionAuthority<String> _authority;
  String? _restoreNamespace;
  String? _account;
  final VfTransactionalJournal _journal;
  final VfDiagnosticWriter? _diagnostics;
  final VfStorage preferences;
  StreamSubscription<VfSyncJournalSnapshot>? _changes;
  VfSyncCoordinator? _sync;
  Map<String, Object?> data = const {};
  VfSyncJournalSnapshot? snapshot;
  bool isOnline = true;
  bool isBusy = false;
  final _appearance = ValueNotifier((dark: false, locale: 'en'));
  ValueListenable<({bool dark, String locale})> get appearance => _appearance;
  bool get isDark => appearance.value.dark;
  String get locale => appearance.value.locale;
  bool _closed = false;
  String? error;

  bool get signedIn =>
      _account != null && _authority.current != null && _sync != null;
  String? get account => signedIn ? _account : null;
  int get pendingCount =>
      snapshot?.records
          .where(
            (row) => row.command != null && row.status == VfSyncStatus.pending,
          )
          .length ??
      0;

  Future<void> initialize() => _working(() async {
    isOnline = await preferences.read('commerce.online') != false;
    _appearance.value = (
      dark: await preferences.read('commerce.dark') == true,
      locale: await preferences.read('commerce.locale') == 'ar' ? 'ar' : 'en',
    );
    final saved = await preferences.read(_accountPreference);
    if (saved
        case {
          'account': final String account,
          'namespace': final String namespace,
        }
        when accounts.contains(account) && namespace.isNotEmpty) {
      _restoreNamespace = namespace;
      try {
        final active = await _authority.restore(account);
        if (active != null) await _bind(account, active);
      } finally {
        _restoreNamespace = null;
      }
    }
  });

  Future<void> signIn([String account = 'demo-a']) => _working(() async {
    if (!accounts.contains(account) || this.account == account) return;
    await _clearPresentation();
    await _bind(account, await _authority.switchTo(account));
  });

  Future<void> signOut() => _working(() async {
    await _clearPresentation();
    await _authority.signOut();
    await preferences.remove(_accountPreference);
  });

  Future<void> changeOnline(bool value) => _working(() async {
    await preferences.write('commerce.online', value);
    isOnline = value;
    if (value) _sync?.wake();
  });

  Future<void> toggleTheme() => _working(() async {
    final dark = !isDark;
    await preferences.write('commerce.dark', dark);
    _appearance.value = (dark: dark, locale: locale);
  });

  Future<void> swapLocale() => _working(() async {
    final next = locale == 'en' ? 'ar' : 'en';
    await preferences.write('commerce.locale', next);
    _appearance.value = (dark: isDark, locale: next);
  });

  Future<void> submit(String type, [String? sku]) => _working(() async {
    final sync = _sync;
    if (sync == null || !signedIn) return;
    if (type == 'commerce.checkout') {
      await _checkoutOnline(sync);
      return;
    }
    final ticket = await sync.issue();
    final result = await sync.submit(
      ticket,
      VfSyncCommand(type: type, payload: {'sku': ?sku}),
    );
    if (result.status == VfSyncSubmission.accepted) {
      _accept(await sync.status());
    } else {
      error = 'The demo could not confirm this change.';
    }
  });

  Future<void> _checkoutOnline(VfSyncCoordinator sync) async {
    if (!isOnline) {
      error = 'Demo checkout needs an online connection.';
      return;
    }
    final current = await sync.status();
    if (current.records.any(
      (row) =>
          row.command != null &&
          row.status != VfSyncStatus.synced &&
          row.status != VfSyncStatus.failed,
    )) {
      error = 'Wait for the cart to sync before checkout.';
      return;
    }
    final revision = current.base.revision + 1;
    final settled = await sync.reconcile(
      base: (
        revision: revision,
        data: CommerceCart.checkout(current.base.data, revision),
      ),
      coverage: const {},
    );
    if (!settled) error = 'The demo could not confirm checkout.';
  }

  Future<void> _bind(String account, VfSessionGeneration generation) async {
    await _detach();
    final sync = VfSyncCoordinator(
      owner: generation.admission,
      journal: _journal,
      diagnostics: _diagnostics,
      canDispatch: () => isOnline,
      handlers: {
        for (final type in ['commerce.add', 'commerce.favorite'])
          type: (owner, _, command, _) async {
            final state = await _journal.read(owner);
            if (!owner.isOpen) throw StateError('Session closed.');
            return (
              disposition: VfSyncDisposition.acknowledged,
              delivery: VfHttpDeliveryCertainty.potentiallyDelivered,
              baseRevision: state.base.revision + 1,
              authoritativeBase: CommerceCart.apply(state.base.data, command),
            );
          },
      },
    );
    try {
      final state = await sync.status();
      _sync = sync;
      _account = account;
      _changes = sync.changes.listen(_accept);
      _accept(state);
    } catch (_) {
      await sync.close();
      rethrow;
    }
    sync.wake();
  }

  void _accept(VfSyncJournalSnapshot value) {
    if (value.revision < (snapshot?.revision ?? 0)) return;
    snapshot = value;
    data = CommerceCart.projection(value);
    _notify();
  }

  Future<void> _working(Future<void> Function() job) async {
    if (isBusy || _closed) return;
    isBusy = true;
    error = null;
    _notify();
    try {
      await job();
    } on Object {
      error = 'The demo store could not confirm the operation.';
    } finally {
      isBusy = false;
      _notify();
    }
  }

  Future<void> _detach() async {
    await _changes?.cancel();
    _changes = null;
    final sync = _sync;
    _sync = null;
    await sync?.close();
  }

  Future<void> _clearPresentation() async {
    final detaching = _detach();
    _account = null;
    data = const {};
    snapshot = null;
    _notify();
    await detaching;
  }

  void _notify() {
    if (!_closed) notifyListeners();
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _detach();
    _appearance.dispose();
    dispose();
  }
}
