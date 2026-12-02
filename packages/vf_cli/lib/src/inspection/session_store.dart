import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'inspection_exception.dart';
import 'private_host_storage.dart';
import 'session_descriptor.dart';

const int _maxDescriptorBytes = 16 * 1024;
const _sessions = ['.vf', 'sessions'];

final _recordFileName = RegExp(r'^[a-zA-Z0-9_-]{8,128}\.json$');

/// Result of reading the `.vf/sessions` directory.
final class SessionStoreScan {
  SessionStoreScan({
    required List<SessionDescriptor> active,
    required List<SessionDescriptor> expired,
    required this.rejectedCount,
  }) : active = List.unmodifiable(active),
       expired = List.unmodifiable(expired);

  final List<SessionDescriptor> active;
  final List<SessionDescriptor> expired;
  final int rejectedCount;
}

/// Handle to a session descriptor written and owned by this host process.
final class OwnedSessionRecord {
  const OwnedSessionRecord({required this.descriptor, required this.filePath});

  final SessionDescriptor descriptor;
  final String filePath;
}

/// Manages private project-local `.vf/sessions` rendezvous descriptors.
final class SessionStore {
  SessionStore({required this.projectRoot, DateTime Function()? clock})
    : _clock = clock ?? _utcNow;

  static DateTime _utcNow() => DateTime.now().toUtc();

  final String projectRoot;
  final DateTime Function() _clock;

  /// Generates an unpredictable safe record identifier for a new descriptor.
  static String generateRecordId() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    return bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
  }

  /// Publishes [descriptor] exclusively as a private mode-0600 record.
  Future<OwnedSessionRecord> write(SessionDescriptor descriptor) async {
    final storage = PrivateHostStorage.open(projectRoot);
    try {
      if (descriptor.projectRoot != storage.projectRoot) {
        throw const InspectionException(
          InspectionErrorCode.malformedDescriptor,
          'Session descriptor project root must match the canonical project path.',
        );
      }
      final bytes = _encode(descriptor);
      if (bytes.length > _maxDescriptorBytes) {
        throw const InspectionException(
          InspectionErrorCode.malformedDescriptor,
          'Session descriptor exceeds the maximum permitted byte size.',
        );
      }
      final path = _recordPath(descriptor);
      storage.ensurePrivateDirectory(_sessions);
      storage.createFile(path, bytes);
      return OwnedSessionRecord(
        descriptor: descriptor,
        filePath: _absolutePath(storage.projectRoot, path),
      );
    } finally {
      storage.close();
    }
  }

  /// Removes only the exact private record originally written for [owned].
  Future<bool> removeOwned(OwnedSessionRecord owned) async {
    final storage = PrivateHostStorage.open(projectRoot);
    try {
      final path = _recordPath(owned.descriptor);
      if (owned.descriptor.projectRoot != storage.projectRoot ||
          owned.filePath != _absolutePath(storage.projectRoot, path)) {
        return false;
      }
      final expected = _encode(owned.descriptor);
      return expected.length <= _maxDescriptorBytes &&
          storage.removeFile(path, expectedBytes: expected);
    } on InspectionException {
      return false;
    } finally {
      storage.close();
    }
  }

  /// Scans checked private records, counting individually rejected entries.
  /// Unsafe parent directories fail the entire scan.
  Future<SessionStoreScan> scan() async {
    final storage = PrivateHostStorage.open(projectRoot);
    try {
      final now = _clock();
      final active = <SessionDescriptor>[];
      final expired = <SessionDescriptor>[];
      var rejected = 0;
      for (final name in storage.listNames(_sessions)) {
        if (name.startsWith('.tmp-')) continue;
        if (!_recordFileName.hasMatch(name)) {
          rejected++;
          continue;
        }
        try {
          final bytes = storage.readFile([
            ..._sessions,
            name,
          ], maxBytes: _maxDescriptorBytes);
          if (bytes == null) continue;
          final descriptor = _decode(bytes, storage.projectRoot);
          if ('${descriptor.recordId}.json' != name) {
            rejected++;
            continue;
          }
          (descriptor.isExpiredAt(now) ? expired : active).add(descriptor);
        } on InspectionException {
          rejected++;
        }
      }
      active.sort((a, b) => b.createdAt.compareTo(a.createdAt));
      expired.sort((a, b) => b.createdAt.compareTo(a.createdAt));
      return SessionStoreScan(
        active: active,
        expired: expired,
        rejectedCount: rejected,
      );
    } finally {
      storage.close();
    }
  }

  List<String> _recordPath(SessionDescriptor descriptor) => [
    ..._sessions,
    '${descriptor.recordId}.json',
  ];

  String _absolutePath(String root, List<String> relative) =>
      [root, ...relative].join(Platform.pathSeparator);

  List<int> _encode(SessionDescriptor descriptor) =>
      utf8.encode('${jsonEncode(descriptor.toPrivateRecordJson())}\n');

  SessionDescriptor _decode(List<int> bytes, String canonicalRoot) {
    final Object? value;
    try {
      value = jsonDecode(utf8.decode(bytes));
    } on FormatException {
      throw const InspectionException(
        InspectionErrorCode.malformedDescriptor,
        'Session descriptor is not valid UTF-8 JSON.',
      );
    }
    if (value is! Map<String, Object?>) {
      throw const InspectionException(
        InspectionErrorCode.malformedDescriptor,
        'Session descriptor must be a JSON object.',
      );
    }
    return SessionDescriptor.fromJson(
      value,
      expectedProjectRoot: canonicalRoot,
    );
  }
}
