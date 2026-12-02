import 'dart:async';

import 'package:vf_contracts/vf_contracts.dart';

typedef VfHttpCredential = ({int revision, String bearer});

enum VfHttpRefreshResult { replaced, transientFailure, invalidSession }

/// Implementations read the active credential and commit the refresh using
/// the supplied admission and an exact revision compare-and-swap.
abstract interface class VfHttpCredentialAuthority {
  Future<VfHttpCredential?> read(VfSessionAdmission owner);

  Future<VfHttpRefreshResult> refresh(
    VfSessionAdmission owner, {
    required int rejectedRevision,
  });
}

/// Per-generation, per-audience refresh coordination. Credential values live
/// only in the authority. Share this object only between clients of that audience.
final class VfSessionHttpRefresh {
  VfSessionHttpRefresh({
    required this.owner,
    required this.authority,
    required this.audience,
  }) {
    if (!allows(audience) ||
        (audience.path.isNotEmpty && audience.path != '/') ||
        audience.hasQuery) {
      throw ArgumentError('Configure an exact HTTP origin for the audience.');
    }
  }

  final VfSessionAdmission owner;
  final VfHttpCredentialAuthority authority;
  final Uri audience;
  Future<VfHttpRefreshResult>? _inFlight;
  bool _invalidSession = false;

  bool allows(Uri uri) =>
      (audience.scheme == 'https' ||
          (audience.scheme == 'http' &&
              const {
                '127.0.0.1',
                '::1',
                'localhost',
              }.contains(audience.host))) &&
      uri.scheme == audience.scheme &&
      uri.host.isNotEmpty &&
      uri.host == audience.host &&
      uri.port == audience.port &&
      !uri.authority.contains('@') &&
      !uri.hasFragment;

  Future<VfHttpCredential?> read() async {
    if (!owner.isOpen || _invalidSession) return null;
    final value = await authority.read(owner);
    if (!owner.isOpen || _invalidSession || value == null) return null;
    if (value.revision < 0 ||
        value.bearer.isEmpty ||
        value.bearer.length > 8192 ||
        !RegExp(r'^[A-Za-z0-9._~+/-]+=*$').hasMatch(value.bearer)) {
      return null;
    }
    return value;
  }

  /// Cancelling an individual request drops its awaiter. The shared refresh
  /// retains its admission until the authority settles.
  Future<VfHttpCredential?> afterRejection(
    int rejectedRevision, {
    required bool Function() stillWaiting,
  }) async {
    final current = await read();
    if (current == null || !stillWaiting()) return null;
    if (current.revision > rejectedRevision) return current;
    if (current.revision != rejectedRevision) return null;
    final joined = _inFlight;
    final refresh = joined ?? _startRefresh(rejectedRevision);
    final result = await refresh;
    if (result != VfHttpRefreshResult.replaced || !stillWaiting()) return null;
    final replacement = await read();
    return replacement != null && replacement.revision > rejectedRevision
        ? replacement
        : null;
  }

  Future<VfHttpRefreshResult> _startRefresh(int revision) {
    final work = Future.sync(() async {
      if (!owner.isOpen || _invalidSession) {
        return VfHttpRefreshResult.invalidSession;
      }
      final result = await authority.refresh(owner, rejectedRevision: revision);
      if (result == VfHttpRefreshResult.invalidSession) _invalidSession = true;
      return result;
    });
    _inFlight = work.whenComplete(() => _inFlight = null);
    return _inFlight!;
  }
}
