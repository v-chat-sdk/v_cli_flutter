part of '../vf_core.dart';

final class _ResolutionWaiter {
  _ResolutionWaiter(this._requester, this._binding, this._caller, this._from);

  final VfScope _requester;
  final _Binding _binding;
  final VfCancellationSignal? _caller;
  final VfResolution? _from;
  final _result = Completer<_ResolutionValue>();
  VfResolution? _attempt;

  bool get _eligible =>
      _requester.isOpen &&
      !(_caller?.isCancelled ?? false) &&
      (_from?._active ?? true);

  void _attach(VfResolution attempt) {
    _attempt = attempt;
    _requester._waiters.add(this);
    attempt._waiters.add(this);
    _from?._link(this, attempt);

    final caller = _caller;
    if (caller != null) {
      _requester._runtime._watchCaller(caller, this);
    }
  }

  VfResolution? _detach() {
    final attempt = _attempt;
    if (attempt != null) {
      _requester._waiters.remove(this);
      attempt._waiters.remove(this);
      _from?._unlink(this, attempt);
      if (_caller case final caller?) {
        _requester._runtime._callerWaiters[caller]?.remove(this);
      }
      _attempt = null;
    }
    return attempt;
  }

  void _cancel() {
    if (_result.isCompleted) return;
    final attempt = _detach();
    _result.completeError(_requester._cancelled());
    if (attempt != null && _binding.definition._factory) attempt._cancel();
    _requester._runtime._record('request_cancelled', scope: _requester);
  }

  void _fail(VfFailure error, StackTrace stack) {
    if (_result.isCompleted) return;
    if (!_eligible) {
      _cancel();
      return;
    }
    _detach();
    _result.completeError(error, stack);
  }

  bool _deliver(
    _ResolutionValue result,
    Set<_OwnedResource> acquisitions, {
    _OwnedResource? callerHandoff,
    bool rollbackOnRejection = false,
  }) {
    if (_result.isCompleted) return false;
    if (!_eligible) {
      _cancel();
      return false;
    }
    try {
      _from?._receive(result.resources, acquisitions);
    } on VfFailure catch (error, stack) {
      _requester._recordResolutionIssue(error);
      // A fresh factory owns the acquisition until its waiter accepts it.
      if (rollbackOnRejection) rethrow;
      _fail(error, stack);
      return false;
    }
    _requester._observeResolution(_binding, _from);
    // Diagnostics can synchronously fence the requester before delivery.
    if (_result.isCompleted) return false;
    if (!_eligible) {
      _cancel();
      return false;
    }
    callerHandoff?._release(callerHandoff: true);
    _detach();
    _result.complete(result);
    return true;
  }
}
