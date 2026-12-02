part of '../vf_core.dart';

/// An account generation and the scope that owns its private resources.
final class VfSessionGeneration {
  VfSessionGeneration._(this.id, this.scope)
    : _admission = VfSessionAdmission(id, scope.cancellation) {
    scope._sessionGeneration = this;
  }

  final VfGenerationId id;
  final VfScope scope;
  final VfSessionAdmission _admission;
  _SessionAttachment? _attachment;
  final _trackedAttachments = <Object, _SessionAttachment>{};
  List<_SessionAttachment>? _retirementAttachments;
  bool _published = false;
  bool _retirementStarted = false;
  bool _purged = false;

  /// The portable lease for dispatch and delivery under this generation.
  /// Available after publication and permanently fenced on retirement.
  VfSessionAdmission get admission {
    if (!_published) throw _inactive();
    return _admission;
  }

  /// Registers the exact host before it acquires any private attachment.
  /// A headless session can omit this step.
  void attach(VfOwnerAttachment attachment) {
    if (!scope.isOpen || _attachment != null) throw _inactive();
    final owner = attachment.generation;
    if (!scope.isOpen || _attachment != null) throw _inactive();
    if (owner != id) {
      throw scope._runtime._failure(
        'session_attachment_mismatch',
        'session.attach',
        'Bind the host attachment to the exact session generation and writer.',
        {'scopeId': scope.id},
      );
    }
    _attachment = (
      zone: Zone.current,
      withdraw: attachment.withdraw,
      detach: attachment.detach,
    );
  }

  void Function() _trackAttachment(
    void Function() withdraw,
    Future<VfDetachResult> Function() detach,
  ) {
    if (!scope.isOpen || _retirementStarted) throw _inactive();
    final token = Object();
    final attachments = _trackedAttachments;
    attachments[token] = (
      zone: Zone.current,
      withdraw: withdraw,
      detach: detach,
    );
    return () {
      attachments.remove(token);
    };
  }

  List<_SessionAttachment> _beginRetirement() {
    _retirementStarted = true;
    return _retirementAttachments ??= [
      ?_attachment,
      ..._trackedAttachments.values,
    ];
  }

  Future<VfDetachResult> _detachRetirementAttachments(Duration deadline) async {
    final attachments = _retirementAttachments;
    if (attachments == null) return VfDetachResult.pending;
    final results = await Future.wait([
      for (final attachment in attachments)
        _observeDetach(attachment, deadline),
    ]);
    return results.every((result) => result == VfDetachResult.detached)
        ? VfDetachResult.detached
        : VfDetachResult.pending;
  }

  Future<VfDetachResult> _observeDetach(
    _SessionAttachment attachment,
    Duration deadline,
  ) {
    final observed = Future<VfDetachResult>.sync(
      () => attachment.zone.run(() async {
        try {
          return await attachment.detach();
        } catch (_) {
          return VfDetachResult.failed;
        }
      }),
    );
    // An already-created future can belong to an unrelated error zone. If
    // its error cannot reach this observer, the deadline leaves proof pending.
    return observed.timeout(deadline, onTimeout: () => VfDetachResult.pending);
  }

  void _markPurged() {
    _purged = true;
    _trackedAttachments.clear();
    _retirementAttachments = null;
  }

  /// Dispatches and delivers work only while this generation admits it.
  ///
  /// The resolver should also check its admission after any await before it
  /// starts a side effect. Retirement settles the caller even if the resolver
  /// cannot cancel its underlying work.
  Future<T> run<T>(VfSessionResolver<T> resolve) async {
    _requireActive();
    final result = Completer<T>();
    final subscription = scope.cancellation.onCancel(() {
      if (!result.isCompleted) result.completeError(_inactive());
    });
    unawaited(
      Future<T>.sync(() => resolve(_admission)).then<void>(
        (value) {
          if (!result.isCompleted) result.complete(value);
        },
        onError: (Object error, StackTrace stack) {
          if (!result.isCompleted) result.completeError(error, stack);
        },
      ),
    );
    try {
      final value = await result.future;
      _requireActive();
      return value;
    } catch (_) {
      _requireActive();
      rethrow;
    } finally {
      unawaited(subscription.cancel());
    }
  }

  void _requireActive() {
    if (!_published || !scope.isOpen) throw _inactive();
  }

  VfFailure _inactive() => scope._runtime._failure(
    'session_generation_inactive',
    'session.work',
    'Obtain the current session generation before starting private work.',
    {'scopeId': scope.id},
  );
}

typedef _SessionAttachment = ({
  Zone zone,
  void Function() withdraw,
  Future<VfDetachResult> Function() detach,
});
