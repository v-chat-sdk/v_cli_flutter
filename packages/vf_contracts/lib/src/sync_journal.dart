import 'dart:convert';

import 'fenced_store.dart';
import 'session_authority.dart';
import 'sync_outcomes.dart';

typedef VfSyncTicket = ({String id, int ordinal});
typedef VfSyncSubmitResult = ({
  VfSyncSubmission status,
  VfSyncTicket ticket,
  VfSyncStatus? operationStatus,
});
typedef VfSyncBase = ({int revision, Object? data});

/// The same canonical command bytes are compared on every recovery attempt.
final class VfSyncCommand {
  VfSyncCommand({required this.type, required Object? payload})
    : canonical = _encode(type, payload);

  factory VfSyncCommand.fromCanonical(String canonical) {
    if (canonical.length > maxBytes ||
        utf8.encode(canonical).length > maxBytes) {
      throw const FormatException('Sync command exceeds the byte limit.');
    }
    final decoded = jsonDecode(canonical);
    if (decoded is! Map<String, Object?> ||
        decoded['v'] != 1 ||
        decoded['type'] is! String ||
        !decoded.containsKey('payload')) {
      throw const FormatException('Invalid sync command.');
    }
    final command = VfSyncCommand(
      type: decoded['type'] as String,
      payload: decoded['payload'],
    );
    if (command.canonical != canonical) {
      throw const FormatException('Sync command is not canonical.');
    }
    return command;
  }

  static const maxBytes = 16384;
  static final _typePattern = RegExp(r'^[a-zA-Z][a-zA-Z0-9._-]{0,63}$');

  final String type;
  final String canonical;

  /// Returns detached JSON so mutation cannot change this command's identity.
  Object? get payload =>
      (jsonDecode(canonical) as Map<String, Object?>)['payload'];

  static String _encode(String type, Object? payload) {
    if (!_typePattern.hasMatch(type)) {
      throw const FormatException('Invalid sync command type.');
    }
    final active = Set<Object>.identity();
    var total = 0;
    Object? normalize(Object? value, int depth) {
      if (++total > 2048 || depth > 12) {
        throw const FormatException('Sync command exceeds structural limits.');
      }
      if (value == null || value is bool) return value;
      if (value is String && value.length <= maxBytes) return value;
      if (value is int && value.abs() <= 9007199254740991) return value;
      if (value is double && value.isFinite) return value;
      if ((value is! List && value is! Map) || !active.add(value)) {
        throw const FormatException('Unsupported or cyclic sync payload.');
      }
      try {
        if (value is List && value.length <= 256) {
          return [for (final item in value) normalize(item, depth + 1)];
        }
        if (value is Map &&
            value.length <= 256 &&
            value.keys.every((key) => key is String && key.length <= 256)) {
          final keys = value.keys.cast<String>().toList()..sort();
          return {
            for (final key in keys) key: normalize(value[key], depth + 1),
          };
        }
        throw const FormatException('Sync command collection exceeds limits.');
      } finally {
        active.remove(value);
      }
    }

    final encoded = jsonEncode({
      'v': 1,
      'type': type,
      'payload': normalize(payload, 0),
    });
    if (utf8.encode(encoded).length > maxBytes) {
      throw const FormatException('Sync command exceeds the byte limit.');
    }
    return encoded;
  }
}

typedef VfSyncRecord = ({
  VfSyncTicket ticket,
  VfSyncCommand? command,
  VfSyncStatus status,
  int attempts,
  int acceptedAtMillis,
  int? firstAttemptMillis,
  int? attemptStartedMillis,
  int? retryAtMillis,
  bool previouslyPossiblyDelivered,
});

typedef VfSyncJournalSnapshot = ({
  int revision,
  int issuedThrough,
  int receiptFrontier,
  VfSyncBase base,
  List<VfSyncRecord> records,
});

/// Shared state boundary. The journal stores its base and command records
/// together, including any coverage or disposition written by the coordinator.
abstract interface class VfSyncJournal {
  /// Admits one foreground dispatcher for this generation and writer epoch.
  /// An unconfirmed claim must not dispatch. A newer writer can recover it.
  Future<bool> acquireDispatcher(VfSessionAdmission owner, String dispatcherId);

  /// Clears only the caller's exact claim after its dispatch work settles.
  Future<void> releaseDispatcher(VfSessionAdmission owner, String dispatcherId);

  Future<VfSyncJournalSnapshot> read(VfSessionAdmission owner);

  Future<VfBatchCommit> commit(
    VfSessionAdmission owner, {
    required int expectedRevision,
    required VfSyncJournalSnapshot next,
  });
}
