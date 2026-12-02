import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:ffi/ffi.dart';

part 'planned_file_write.dart';
part 'file_conflict.dart';
part 'host_file_publication.dart';
part 'transaction_exception.dart';
part 'transaction_result.dart';

/// Injectable file write callback used for deterministic failure testing.
typedef FileWriteCallback = Future<void> Function(File file, String content);

/// Observable boundaries used by host-conformance and interruption tests.
enum ReviewedTransactionPhase {
  afterPreparation,
  beforePublish,
  beforeNativePublish,
  afterPublish,
  beforeRollback,
  afterCommit,
  afterJournalCleanup,
}

typedef ReviewedTransactionCheckpoint = Future<void> Function(
  ReviewedTransactionPhase phase,
  String? relativePath,
);

/// Applies deterministic, path-safe file writes with conflict checks and rollback.
final class GeneratedFileTransaction {
  GeneratedFileTransaction({
    required this.rootDirectory,
    FileWriteCallback? writeFile,
    this.reviewedCheckpoint,
  }) : _writeFile = writeFile ?? _defaultWriteFile;

  final String rootDirectory;
  final FileWriteCallback _writeFile;
  final ReviewedTransactionCheckpoint? reviewedCheckpoint;

  /// Maximum size of a file image read or published by the reviewed host.
  static const reviewedFileImageMaxBytes = _maxImageBytes;

  /// Validates the same typed path sets and counts at preview and at apply.
  static void validateReviewedFilePaths({
    required List<PlannedFileWrite> writes,
    required Iterable<String> removalPaths,
    required Iterable<String> witnessPaths,
  }) {
    if (writes.length > _maxFiles) {
      throw const TransactionException(
        'Reviewed writes exceed the file limit.',
      );
    }
    if (writes.length + removalPaths.length > _maxFiles) {
      throw const TransactionException(
        'Reviewed file effects exceed the file limit.',
      );
    }
    if (witnessPaths.length > _maxFiles) {
      throw const TransactionException(
        'Reviewed witnesses exceed the file limit.',
      );
    }
    _validatePathSet([
      for (final write in writes) _reviewedPath(write.relativePath),
      for (final path in removalPaths) _reviewedPath(path),
      for (final path in witnessPaths)
        _reviewedPath(path, readOnlyWitness: true),
    ]);
  }

  /// Normalizes and validates a relative path so it cannot escape [rootDirectory].
  static String normalizeSafeRelativePath(String relativePath) {
    if (relativePath.isEmpty || relativePath.contains('\u0000')) {
      throw ArgumentError.value(
        relativePath,
        'relativePath',
        'Path must be non-empty and must not contain null bytes.',
      );
    }
    final normalized = relativePath.replaceAll(r'\', '/');
    if (normalized.startsWith('/') ||
        RegExp(r'^[a-zA-Z]:').hasMatch(normalized)) {
      throw ArgumentError.value(
        relativePath,
        'relativePath',
        'Path must be relative to the project root.',
      );
    }
    final segments = normalized
        .split('/')
        .where((segment) => segment.isNotEmpty)
        .toList();
    if (segments.isEmpty) {
      throw ArgumentError.value(
        relativePath,
        'relativePath',
        'Path must resolve to a file inside the project root.',
      );
    }
    for (final segment in segments) {
      if (segment == '.' || segment == '..') {
        throw ArgumentError.value(
          relativePath,
          'relativePath',
          'Path must not contain "." or ".." traversal segments.',
        );
      }
    }
    return segments.join('/');
  }

  /// Checks every planned write for unsafe paths, symlinks, or disallowed overwrites.
  Future<List<FileConflict>> checkConflicts(
    List<PlannedFileWrite> writes,
  ) async {
    final conflicts = <FileConflict>[];
    final seen = <String>{};
    for (final write in writes) {
      final safePath = normalizeSafeRelativePath(write.relativePath);
      if (!seen.add(safePath)) {
        conflicts.add(
          FileConflict(
            relativePath: safePath,
            reason: 'Duplicate planned write target.',
          ),
        );
        continue;
      }
      final pathConflict = _pathConflict(safePath);
      if (pathConflict != null) {
        conflicts.add(pathConflict);
        continue;
      }
      final file = _resolveFile(safePath);
      if (await file.exists() && !write.allowOverwrite) {
        final existing = await file.readAsBytes();
        if (!_sameBytes(existing, utf8.encode(write.content))) {
          conflicts.add(_existingDestination(safePath));
        }
      }
    }
    return conflicts;
  }

  /// Validates and applies [writes], rolling back all CLI-owned mutations on error.
  Future<TransactionResult> apply(
    List<PlannedFileWrite> writes, {
    bool dryRun = false,
  }) async {
    final normalizedWrites = [
      for (final write in writes)
        PlannedFileWrite(
          relativePath: normalizeSafeRelativePath(write.relativePath),
          content: write.content,
          allowOverwrite: write.allowOverwrite,
        ),
    ];
    final conflicts = await checkConflicts(normalizedWrites);
    if (conflicts.isNotEmpty) {
      throw _conflictException(conflicts);
    }
    if (dryRun) {
      return TransactionResult(
        writtenPaths: [
          for (final write in normalizedWrites) write.relativePath,
        ],
        dryRun: true,
      );
    }

    final createdDirectories = <Directory>[];
    final createdFiles = <String>[];
    final backups = <(String, List<int>)>[];
    final writtenPaths = <String>[];

    try {
      for (final write in normalizedWrites) {
        final path = write.relativePath;
        if (_pathConflict(path) case final conflict?) {
          throw _conflictException([conflict]);
        }
        final target = _resolveFile(path);
        _ensureParentDirectories(target.parent, createdDirectories);
        if (target.existsSync()) {
          final original = target.readAsBytesSync();
          if (_sameBytes(original, utf8.encode(write.content))) {
            writtenPaths.add(path);
            continue;
          }
          if (!write.allowOverwrite) {
            throw _conflictException([_existingDestination(path)]);
          }
          backups.add((path, original));
        } else {
          try {
            target.createSync(exclusive: true);
          } on PathExistsException {
            throw _conflictException([_existingDestination(path)]);
          }
          createdFiles.add(path);
        }
        await _writeFile(target, write.content);
        writtenPaths.add(path);
      }
      return TransactionResult(writtenPaths: writtenPaths, dryRun: false);
    } catch (error) {
      final rollbackFailures = await _rollback(
        backups: backups,
        createdFiles: createdFiles,
        createdDirectories: createdDirectories,
      );
      if (rollbackFailures.isNotEmpty) {
        throw TransactionException(
          'Failed while writing generated files: $error\n'
          'Rollback was incomplete. Review these paths before retrying:\n'
          '${rollbackFailures.join('\n')}',
        );
      }
      throw TransactionException(
        'Failed while writing generated files and rolled back changes: $error',
        conflicts: error is TransactionException ? error.conflicts : const [],
        rolledBack: true,
      );
    }
  }

  /// Publishes reviewed UTF-8 writes and captures reviewed removal inodes.
  /// Each removal must name a present file and supply its previous SHA-256.
  /// The caller separately validates the intent and authorizes its digest.
  /// Read-only witnesses are checked under the same project lock before staging.
  /// Witness paths also admit literal `@` and `+` in otherwise safe segments.
  /// Independent editors can still change a witness after that check.
  Future<TransactionResult> applyReviewed(
    List<PlannedFileWrite> writes, {
    required String transactionId,
    required Map<String, String?> expectedSha256,
    Map<String, String?> expectedWitnessSha256 = const {},
    Map<String, String> expectedRemovalSha256 = const {},
    void Function()? recheckWorkspaceResolution,
  }) async {
    _validateId(transactionId);
    return _onReviewedHost(
      rootDirectory,
      (host) => _applyReviewed(
        host,
        transactionId,
        writes,
        expectedSha256,
        expectedWitnessSha256,
        expectedRemovalSha256,
        reviewedCheckpoint,
        recheckWorkspaceResolution,
      ),
      lock: true,
    );
  }

  /// Reads scaffold anchors through the reviewed, no-follow host boundary.
  Future<Map<String, Uint8List?>> readNewProjectAnchors(List<String> paths) =>
      _onReviewedHost(
        rootDirectory,
        (host) => {
          for (final path in paths)
            path: _readScaffoldAnchor(host, normalizeSafeRelativePath(path)),
        },
        lock: false,
      );

  /// Materializes a project privately and exclusively moves the complete
  /// directory into the qualified, still-unoccupied destination.
  /// Each create owns its own stage. The exclusive rename arbitrates two
  /// creates for the same leaf without locking their shared output parent.
  static Future<({T result, String realizedSha256, String? cleanupWarning})>
  publishNewProject<T>({
    required String parent,
    required String name,
    required Future<void> Function() preflight,
    required Future<T> Function(String stage) materialize,
  }) {
    final leaf = normalizeSafeRelativePath(name);
    if (leaf != name || leaf.contains('/')) {
      throw ArgumentError.value(name, 'name', 'Expected one directory name.');
    }
    final absolute = Directory(parent).absolute.path
        .replaceFirst(RegExp(r'/+$'), '');
    // Dart exposes macOS temporary paths using these built-in OS aliases.
    final canonical =
        Platform.isMacOS && RegExp(r'^/(tmp|var)(/|$)').hasMatch(absolute)
        ? '/private$absolute'
        : absolute;
    return _onReviewedHost(canonical, (host) async {
      if (host.inspect(leaf) != null) {
        throw _reviewedConflict(
          leaf,
          'The project destination already exists. Choose a new name or output parent.',
        );
      }
      await preflight();
      final random = Random.secure();
      final nonce = List.generate(
        16,
        (_) => random.nextInt(256),
      ).map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
      final privateName = '.vf-create-$nonce';
      host.createDirectory(privateName, mode: 0x1c0);
      final wrapper = host.inspect(privateName);
      if (wrapper == null || !host.isPrivateDirectory(wrapper)) {
        throw _reviewedConflict(
          privateName,
          'Could not verify private creation staging.',
        );
      }
      final staged = '$privateName/$leaf';
      var ancestryUncertain = false;
      var published = false;
      late final T result;
      late final String realized;
      String? cleanupWarning;
      try {
        host.createDirectory(leaf, stage: privateName, mode: 0x1ed);
        final source = host.inspect(staged)!;
        result = await materialize('$canonical/$staged');
        await host.movePinned(
          staged,
          leaf,
          sourceParent: wrapper.identity,
          destinationParent: host.rootIdentity,
          before: () async {
            _assertStage(host, privateName, wrapper.identity);
            if (host.inspect(staged)?.identity != source.identity) {
              throw _reviewedConflict(
                staged,
                'The staged project directory changed.',
              );
            }
            realized = _creationTreeDigest(host, staged);
          },
        );
        published = true;
      } on _PinnedAncestryChanged catch (error) {
        ancestryUncertain = true;
        throw _reviewedConflict(
          leaf,
          'Publication ancestry changed. Inspect the destination and the private stage "$canonical/$privateName" before retrying. ${error.ancestryError}',
        );
      } finally {
        if (!ancestryUncertain) {
          try {
            host.removeCreationStage(privateName, wrapper.identity);
          } on FileSystemException catch (error) {
            final message =
                'Could not safely remove creation staging at "$canonical/$privateName". Inspect it and the destination before retrying. $error';
            if (!published) throw _reviewedConflict(privateName, message);
            cleanupWarning = message;
          }
        }
      }
      return (
        result: result,
        realizedSha256: realized,
        cleanupWarning: cleanupWarning,
      );
    }, lock: false);
  }

  /// Lists command-owned recovery record names without taking a project lock
  /// or modifying a project. Explicit recovery validates the selected record.
  Future<List<String>> pendingReviewedTransactions() =>
      _onReviewedHost(rootDirectory, _pendingIds, lock: false);

  /// Rolls back a prepared record, or finishes cleanup of a committed record.
  /// Competing edits remain in the project or at the reported private slot.
  Future<TransactionResult> recoverReviewed({
    required String transactionId,
  }) async {
    _validateId(transactionId);
    return _onReviewedHost(
      rootDirectory,
      (host) => _recoverReviewed(host, transactionId, reviewedCheckpoint),
      lock: true,
    );
  }

  File _resolveFile(String normalizedRelativePath) {
    final nativeRelative = normalizedRelativePath.replaceAll(
      '/',
      Platform.pathSeparator,
    );
    return File('$rootDirectory${Platform.pathSeparator}$nativeRelative');
  }

  FileConflict? _pathConflict(String normalizedRelativePath) {
    final segments = normalizedRelativePath.split('/');
    var current = rootDirectory;
    for (var depth = 0; depth <= segments.length; depth++) {
      final type = FileSystemEntity.typeSync(current, followLinks: false);
      if (type == FileSystemEntityType.notFound) return null;
      final isTarget = depth == segments.length;
      final expected = isTarget
          ? FileSystemEntityType.file
          : FileSystemEntityType.directory;
      if (type != expected) {
        final location = depth == 0 ? current : segments.take(depth).join('/');
        final problem = switch (type) {
          FileSystemEntityType.link => 'is a symbolic link',
          _ when isTarget => 'is not a regular file',
          _ => 'is not a directory',
        };
        return FileConflict(
          relativePath: normalizedRelativePath,
          reason: '"$location" $problem.',
        );
      }
      if (!isTarget) {
        current = '$current${Platform.pathSeparator}${segments[depth]}';
      }
    }
    return null;
  }

  void _ensureParentDirectories(
    Directory parent,
    List<Directory> createdDirectories,
  ) {
    final rootNormalized = Directory(rootDirectory).absolute.path;
    final missing = <Directory>[];
    var current = parent.absolute;
    while (!current.existsSync()) {
      missing.add(current);
      if (current.path == rootNormalized) break;
      final next = current.parent;
      if (next.path == current.path) break;
      current = next;
    }
    for (final dir in missing.reversed) {
      dir.createSync();
      createdDirectories.add(dir);
    }
  }

  Future<List<String>> _rollback({
    required List<(String, List<int>)> backups,
    required List<String> createdFiles,
    required List<Directory> createdDirectories,
  }) async {
    final failures = <String>[];
    Future<void> attempt(String path, Future<void> Function() action) async {
      try {
        await action();
      } catch (error) {
        failures.add('$path: $error');
      }
    }

    for (final path in createdFiles.reversed) {
      await attempt(path, () async {
        if (_pathConflict(path) case final conflict?) {
          throw FileSystemException(conflict.reason);
        }
        final file = _resolveFile(path);
        if (file.existsSync()) await file.delete();
      });
    }
    for (final (path, originalBytes) in backups.reversed) {
      await attempt(path, () async {
        if (_pathConflict(path) case final conflict?) {
          throw FileSystemException(conflict.reason);
        }
        await _resolveFile(path).writeAsBytes(originalBytes, flush: true);
      });
    }
    for (final directory in createdDirectories.reversed) {
      await attempt(directory.path, () async {
        if (FileSystemEntity.typeSync(directory.path, followLinks: false) ==
                FileSystemEntityType.directory &&
            directory.listSync().isEmpty) {
          await directory.delete();
        }
      });
    }
    return failures;
  }
}

FileConflict _existingDestination(String path) => FileConflict(
  relativePath: path,
  reason: 'Destination already exists with different content.',
);

TransactionException _conflictException(List<FileConflict> conflicts) =>
    TransactionException(
      'Conflicting generated destinations:\n${conflicts.join('\n')}\n'
      'Choose a different name or move the conflicting path and retry.',
      conflicts: conflicts,
    );

bool _sameBytes(List<int> left, List<int> right) {
  if (left.length != right.length) return false;
  for (var index = 0; index < left.length; index++) {
    if (left[index] != right[index]) return false;
  }
  return true;
}

Future<void> _defaultWriteFile(File file, String content) =>
    file.writeAsString(content, flush: true);

const _stagePrefix = '.vf-transaction-';
const _stateDirectory = '.vf';
const _retainedPrefix = 'retained-transaction-';
const _settlementTemporary = 'settlement.preparing';
const _journalName = 'journal.json';
const _journalTemporary = 'journal.preparing';
const _committed = 'committed';
const _undone = 'rolled-back';
const _maxFiles = 256;
const _maxAncestors = 512;
const _maxPlanBytes = 32 * 1024 * 1024;
final _sha256Pattern = RegExp(r'^[0-9a-f]{64}$');
final _safeSegment = RegExp(r'^[a-zA-Z0-9_. -]+$');
final _safeWitnessSegment = RegExp(r'^[a-zA-Z0-9_. @+-]+$');
bool _isSha256(String value) =>
    value.length == 64 && _sha256Pattern.hasMatch(value);

// A null postimage denotes a removal with an exact original and no candidate.
typedef _ReviewedFile = ({
  String path,
  String? before,
  _FileIdentity? original,
  String? after,
  _FileIdentity? candidate,
});
typedef _Journal = ({
  _FileIdentity stage,
  List<_ReviewedFile> files,
  Map<String, _FileIdentity> existingParents,
  Map<String, _FileIdentity> createdParents,
});

String _reviewedPath(
  String path, {
  bool directory = false,
  bool readOnlyWitness = false,
}) {
  final segmentPattern = readOnlyWitness ? _safeWitnessSegment : _safeSegment;
  try {
    if (GeneratedFileTransaction.normalizeSafeRelativePath(path) != path ||
        path.length > 900 ||
        path.toLowerCase().startsWith(_stagePrefix) ||
        (!directory && path.toLowerCase() == _stateDirectory) ||
        path.toLowerCase().startsWith('$_stateDirectory/$_retainedPrefix') ||
        path
            .split('/')
            .any(
              (part) =>
                  segmentPattern.matchAsPrefix(part)?.end != part.length ||
                  part.length > 255 ||
                  part.startsWith(' ') ||
                  part.endsWith(' ') ||
                  part.endsWith('.'),
            )) {
      throw const FormatException('Expected an exact, safe relative path.');
    }
    return path;
  } on FormatException catch (error) {
    throw _reviewedConflict(path, error.message);
  } on ArgumentError catch (error) {
    throw _reviewedConflict(path, error.message.toString());
  }
}

Iterable<String> _parents(String path) sync* {
  for (
    var index = path.indexOf('/');
    index >= 0;
    index = path.indexOf('/', index + 1)
  ) {
    yield path.substring(0, index);
  }
}

void _validateId(String transactionId) {
  if (!_isSha256(transactionId)) {
    throw const TransactionException(
      'The transaction ID must be a canonical lowercase SHA-256 digest.',
    );
  }
}

TransactionException _reviewedConflict(String path, String reason) =>
    TransactionException(
      '$path: $reason',
      conflicts: [FileConflict(relativePath: path, reason: reason)],
    );

String _digest(List<int> bytes) => sha256.convert(bytes).toString();

List<String> _pendingIds(_HostFilePublication host) =>
    host
        .names()
        .where((name) => name.startsWith(_stagePrefix))
        .map((name) => name.substring(_stagePrefix.length))
        .where(_isSha256)
        .toList()
      ..sort();

Uint8List? _readScaffoldAnchor(_HostFilePublication host, String path) =>
    host.inspect(path) == null ? null : host.readFile(path).bytes;

String _creationTreeDigest(_HostFilePublication host, String stage) {
  final inventory = <(String, String, int)>[];
  var entries = 0;
  var bytes = 0;
  void visit(String relative, int depth) {
    if (depth > 32) {
      throw _reviewedConflict(
        relative,
        'The staged scaffold exceeds the directory depth limit.',
      );
    }
    final directory = relative.isEmpty ? stage : '$stage/$relative';
    final children = host.names(directory)..sort();
    final seen = <String>{};
    for (final name in children) {
      final path = relative.isEmpty ? name : '$relative/$name';
      final native = '$stage/$path';
      if (++entries > 4096 || !seen.add(name.toLowerCase())) {
        throw _reviewedConflict(
          path,
          'The staged scaffold exceeds its entry limit or has a case collision.',
        );
      }
      final entry = host.inspect(native);
      switch ((entry?.mode ?? 0) & _typeMask) {
        case _directoryKind:
          inventory.add((path, 'directory', entry!.mode & 0x1ff));
          visit(path, depth + 1);
        case _regularKind:
          final image = host.readFile(native);
          if (entry!.identity != image.identity) {
            throw _reviewedConflict(
              path,
              'Staged scaffold file identity changed.',
            );
          }
          bytes += image.bytes.length;
          if (bytes > 64 * 1024 * 1024) {
            throw _reviewedConflict(
              path,
              'The staged scaffold exceeds the 64 MiB review limit.',
            );
          }
          inventory.add((path, _digest(image.bytes), entry.mode & 0x1ff));
        default:
          throw _reviewedConflict(
            path,
            'Unexpected symbolic link or nonregular staged scaffold entry.',
          );
      }
    }
  }

  visit('', 0);
  return _digest(
    utf8.encode(
      jsonEncode([
        for (final (path, content, mode) in inventory) [path, content, mode],
      ]),
    ),
  );
}

Future<T> _onReviewedHost<T>(
  String root,
  FutureOr<T> Function(_HostFilePublication host) operation, {
  required bool lock,
}) async {
  _HostFilePublication? host;
  try {
    host = _HostFilePublication.open(root, lock: lock);
    return await operation(host);
  } on FileSystemException catch (error) {
    throw _reviewedConflict(
      error.path ?? '.',
      '${error.message}. ${error.osError ?? ''}',
    );
  } finally {
    host?.close();
  }
}

String _slot(String stage, int index) => '$stage/file-$index';
String _directorySlot(String stage, int index) => '$stage/directory-$index';

void _assertStage(
  _HostFilePublication host,
  String stage, [
  _FileIdentity? expected,
]) {
  final entry = host.inspect(stage);
  if (entry == null ||
      !host.isPrivateDirectory(entry) ||
      (expected != null && entry.identity != expected)) {
    throw _reviewedConflict(
      stage,
      'The private recovery directory is missing or has changed.',
    );
  }
}

void _checkParents(_HostFilePublication host, String path, _Journal journal) {
  host.assertRoot();
  for (final parent in _parents(path)) {
    final identity =
        journal.existingParents[parent] ?? journal.createdParents[parent];
    final entry = host.inspect(parent);
    if (entry == null ||
        entry.mode & _typeMask != _directoryKind ||
        entry.identity != identity) {
      throw _reviewedConflict(path, 'Parent directory "$parent" changed.');
    }
  }
}

_FileIdentity _parentIdentity(
  _HostFilePublication host,
  String path,
  _Journal journal,
) {
  final separator = path.lastIndexOf('/');
  if (separator < 0) return host.rootIdentity;
  final parent = path.substring(0, separator);
  return journal.existingParents[parent] ?? journal.createdParents[parent]!;
}

({String hash, _FileIdentity identity})? _fileImage(
  _HostFilePublication host,
  String path,
) {
  if (host.inspect(path) == null) return null;
  final image = host.readFile(path);
  return (hash: _digest(image.bytes), identity: image.identity);
}

({String hash, _FileIdentity identity})? _originalImage(_ReviewedFile file) =>
    file.original == null
    ? null
    : (hash: file.before!, identity: file.original!);

List<FileConflict> _conflictsOf(Object error, String path) => switch (error) {
  TransactionException(:final conflicts) when conflicts.isNotEmpty => conflicts,
  (ancestryError: final FileSystemException failure) => [
    FileConflict(
      relativePath: path,
      reason:
          'Pinned directory ancestry changed during a native move. $failure',
    ),
  ],
  _ => [FileConflict(relativePath: path, reason: error.toString())],
};

Map<String, Object> _identityJson(_FileIdentity identity) => {
  'device': identity.device,
  'inode': identity.inode,
};

_FileIdentity _readIdentity(Object? raw) {
  if (raw case {'device': final int device, 'inode': final int inode}
      when raw.length == 2 && inode > 0) {
    return (device: device, inode: inode);
  }
  throw const FormatException('Invalid journal identity.');
}

List<int> _encodeJournal(String id, _FileIdentity root, _Journal journal) =>
    utf8.encode(
      jsonEncode({
        'schemaVersion': journal.files.any((file) => file.after == null)
            ? 2
            : 1,
        'id': id,
        'root': _identityJson(root),
        'stage': _identityJson(journal.stage),
        'files': [
          for (final file in journal.files)
            {
              'path': file.path,
              'before': file.before,
              'original': file.original == null
                  ? null
                  : _identityJson(file.original!),
              'after': file.after,
              'candidate': file.candidate == null
                  ? null
                  : _identityJson(file.candidate!),
            },
        ],
        'existingParents': {
          for (final MapEntry(:key, :value) in journal.existingParents.entries)
            key: _identityJson(value),
        },
        'createdParents': {
          for (final MapEntry(:key, :value) in journal.createdParents.entries)
            key: _identityJson(value),
        },
      }),
    );

_Journal _decodeJournal(
  List<int> bytes,
  String id,
  _FileIdentity root,
  _FileIdentity stage,
) {
  final raw = jsonDecode(utf8.decode(bytes));
  final version = raw is Map<String, Object?> ? raw['schemaVersion'] : null;
  if (raw is! Map<String, Object?> ||
      raw.length != 7 ||
      version is! int ||
      (version != 1 && version != 2) ||
      raw['id'] != id ||
      _readIdentity(raw['root']) != root ||
      _readIdentity(raw['stage']) != stage ||
      raw['files'] is! List ||
      (raw['files'] as List).isEmpty ||
      (raw['files'] as List).length > _maxFiles) {
    throw const FormatException(
      'Journal version, root, stage or transaction does not match.',
    );
  }
  final files = <_ReviewedFile>[];
  for (final entry in raw['files'] as List) {
    if (entry is! Map<String, Object?> ||
        entry.length != 5 ||
        !entry.containsKey('before') ||
        !entry.containsKey('original') ||
        !entry.containsKey('candidate') ||
        !entry.containsKey('after') ||
        entry['path'] is! String) {
      throw const FormatException('Invalid journal file record.');
    }
    final path = _reviewedPath(entry['path'] as String);
    final before = entry['before'];
    final after = entry['after'];
    final original = entry['original'] == null
        ? null
        : _readIdentity(entry['original']);
    final candidate = entry['candidate'] == null
        ? null
        : _readIdentity(entry['candidate']);
    final noPreimage = before == null;
    if ((before != null && (before is! String || !_isSha256(before))) ||
        noPreimage != (original == null) ||
        (original != null && original.device != root.device) ||
        (candidate != null && candidate.device != root.device)) {
      throw const FormatException('Invalid journal file preimage or identity.');
    }
    if (after == null) {
      if (version != 2 || noPreimage || candidate != null) {
        throw const FormatException('Invalid journal removal image.');
      }
    } else if (after is! String ||
        !_isSha256(after) ||
        (before == after) != (candidate == null)) {
      throw const FormatException('Invalid journal file postimage.');
    }
    files.add((
      path: path,
      before: before as String?,
      original: original,
      after: after as String?,
      candidate: candidate,
    ));
  }

  Map<String, _FileIdentity> readParents(Object? data) {
    if (data is! Map<String, Object?> || data.length > _maxAncestors) {
      throw const FormatException('Invalid journal parent records.');
    }
    return {
      for (final MapEntry(:key, :value) in data.entries)
        _reviewedPath(key, directory: true): _readIdentity(value),
    };
  }

  final existing = readParents(raw['existingParents']);
  final created = readParents(raw['createdParents']);
  final all = <String, _FileIdentity>{...existing, ...created};
  final expectedParents = files.expand((file) => _parents(file.path)).toSet();
  if (all.length != existing.length + created.length ||
      all.length != expectedParents.length ||
      all.length > _maxAncestors ||
      !all.keys.every(expectedParents.contains) ||
      all.values.any((identity) => identity.device != root.device)) {
    throw const FormatException(
      'Journal parent set does not match the file set.',
    );
  }
  _validatePathSet(files.map((file) => file.path));
  var removalSeen = false;
  for (final file in files) {
    if (file.after == null) {
      removalSeen = true;
      if (!_parents(file.path).every(existing.containsKey)) {
        throw const FormatException('Removal ancestors must already exist.');
      }
    } else if (removalSeen) {
      throw const FormatException('Journal removals must follow writes.');
    }
  }
  if (version == 2 && !removalSeen) {
    throw const FormatException('A v2 journal must contain a removal.');
  }
  final seen = existing.keys.toSet();
  for (final path in created.keys) {
    if (!_parents(path).every(seen.contains)) {
      throw const FormatException('Invalid journal directory order.');
    }
    seen.add(path);
  }
  final identities = [
    stage,
    root,
    ...all.values,
    for (final file in files) ?file.candidate,
    for (final file in files) ?file.original,
  ];
  if (identities.toSet().length != identities.length) {
    throw const FormatException('Journal repeats an owned identity.');
  }
  return (
    stage: stage,
    files: files,
    existingParents: existing,
    createdParents: created,
  );
}

void _validatePathSet(Iterable<String> filePaths) {
  final fileKeys = <String>{};
  final directorySpellings = <String, String>{};
  for (final path in filePaths) {
    final key = path.toLowerCase();
    if (!fileKeys.add(key)) {
      throw _reviewedConflict(path, 'Duplicate or aliased planned file.');
    }
    if (directorySpellings.containsKey(key)) {
      throw _reviewedConflict(
        path,
        'A planned file cannot also be a planned directory.',
      );
    }
    for (final parent in _parents(path)) {
      final parentKey = parent.toLowerCase();
      if (fileKeys.contains(parentKey)) {
        throw _reviewedConflict(
          path,
          'A planned file cannot also be a planned directory.',
        );
      }
      if (directorySpellings.putIfAbsent(parentKey, () => parent) != parent) {
        throw _reviewedConflict(
          path,
          'Planned directory "$parent" has an aliased spelling.',
        );
      }
    }
  }
}

typedef _PreparedFile = ({
  String path,
  String? before,
  _FileIdentity? original,
  String after,
  List<int> content,
  int mode,
});

void _checkWitnesses(
  _HostFilePublication host,
  Map<String, String?> witnesses,
) {
  for (final MapEntry(key: path, value: expected) in witnesses.entries) {
    if (expected != null && !_isSha256(expected)) {
      throw _reviewedConflict(path, 'Invalid reviewed SHA-256 witness.');
    }
    try {
      for (final parent in _parents(path)) {
        final entry = host.inspect(parent);
        if (entry != null && entry.mode & _typeMask != _directoryKind) {
          throw _reviewedConflict(
            path,
            'Witness parent "$parent" is not a directory.',
          );
        }
      }
      if (_fileImage(host, path)?.hash != expected) {
        throw _reviewedConflict(
          path,
          'Read-only witness changed since review.',
        );
      }
    } on FileSystemException catch (error) {
      throw _reviewedConflict(path, error.toString());
    }
  }
}

void _recordReviewedParents(
  _HostFilePublication host,
  String path,
  Map<String, _FileIdentity> existing,
  Set<String> missing, {
  bool requireExisting = false,
}) {
  for (final parent in _parents(path)) {
    final entry = host.inspect(parent);
    if (entry == null) {
      if (requireExisting) {
        throw _reviewedConflict(path, 'Removal parent "$parent" is absent.');
      }
      missing.add(parent);
    } else if (entry.mode & _typeMask != _directoryKind) {
      throw _reviewedConflict(
        path,
        'Parent "$parent" is not a regular directory.',
      );
    } else if (existing.putIfAbsent(parent, () => entry.identity) !=
        entry.identity) {
      throw _reviewedConflict(
        path,
        'Parent "$parent" changed during preflight.',
      );
    }
    if (existing.containsKey(parent) && missing.contains(parent)) {
      throw _reviewedConflict(
        path,
        'Parent "$parent" changed during preflight.',
      );
    }
  }
}

Future<TransactionResult> _applyReviewed(
  _HostFilePublication host,
  String id,
  List<PlannedFileWrite> writes,
  Map<String, String?> expected,
  Map<String, String?> witnesses,
  Map<String, String> expectedRemovals,
  ReviewedTransactionCheckpoint? checkpoint,
  void Function()? recheckWorkspaceResolution,
) async {
  final pending = _pendingIds(host);
  if (pending.isNotEmpty) {
    throw TransactionException(
      'Project recovery is pending for ${pending.join(', ')}. Inspect and recover that transaction before applying another plan.',
    );
  }
  GeneratedFileTransaction.validateReviewedFilePaths(
    writes: writes,
    removalPaths: expectedRemovals.keys,
    witnessPaths: witnesses.keys,
  );
  if (expected.length != writes.length) {
    throw const TransactionException(
      'Reviewed writes and preimages must form the same file set.',
    );
  }
  final existingParents = <String, _FileIdentity>{};
  final missingParents = <String>{};
  final prepared = <_PreparedFile>[];
  var totalBytes = 0;
  for (final write in writes) {
    final path = write.relativePath;
    try {
      final before = expected[path];
      if (!expected.containsKey(path) ||
          (before != null && !_isSha256(before))) {
        throw _reviewedConflict(
          path,
          'Missing or invalid reviewed SHA-256 preimage.',
        );
      }
      _recordReviewedParents(host, path, existingParents, missingParents);
      final content = utf8.encode(write.content);
      final after = _digest(content);
      final entry = host.inspect(path);
      final image = entry == null ? null : host.readFile(path);
      if ((image == null ? null : _digest(image.bytes)) != before ||
          (image != null && image.identity != entry!.identity)) {
        throw _reviewedConflict(
          path,
          'Destination does not match the reviewed preimage.',
        );
      }
      if (before != null && before != after && !write.allowOverwrite) {
        throw _reviewedConflict(
          path,
          'Overwrite permission is missing from the reviewed write.',
        );
      }
      totalBytes += content.length + (image?.bytes.length ?? 0);
      if (content.length > _maxImageBytes ||
          totalBytes > _maxPlanBytes ||
          existingParents.length + missingParents.length > _maxAncestors) {
        throw _reviewedConflict(
          path,
          'Reviewed transaction exceeds its staging limits.',
        );
      }
      prepared.add((
        path: path,
        before: before,
        original: image?.identity,
        after: after,
        content: content,
        mode: entry == null ? 0x1a4 : entry.mode & 0x1ff,
      ));
    } on FileSystemException catch (error) {
      throw _reviewedConflict(path, error.toString());
    }
  }
  final removals = <_ReviewedFile>[];
  for (final path in expectedRemovals.keys.toList()..sort()) {
    final before = expectedRemovals[path]!;
    if (!_isSha256(before)) {
      throw _reviewedConflict(
        path,
        'Invalid reviewed SHA-256 removal preimage.',
      );
    }
    try {
      _recordReviewedParents(
        host,
        path,
        existingParents,
        missingParents,
        requireExisting: true,
      );
      final image = host.readFile(path);
      if (_digest(image.bytes) != before) {
        throw _reviewedConflict(
          path,
          'Removal target does not match the reviewed preimage.',
        );
      }
      totalBytes += image.bytes.length;
      if (totalBytes > _maxPlanBytes ||
          existingParents.length + missingParents.length > _maxAncestors) {
        throw _reviewedConflict(
          path,
          'Reviewed transaction exceeds its staging limits.',
        );
      }
      removals.add((
        path: path,
        before: before,
        original: image.identity,
        after: null,
        candidate: null,
      ));
    } on FileSystemException catch (error) {
      throw _reviewedConflict(path, error.toString());
    }
  }
  _checkWitnesses(host, witnesses);
  recheckWorkspaceResolution?.call();
  if (prepared.isEmpty && removals.isEmpty) {
    return const TransactionResult(writtenPaths: [], dryRun: false);
  }

  _inspectStateDirectory(host);
  final stage = '$_stagePrefix$id';
  host.createDirectory(stage, mode: 0x1c0);
  final createdArtifacts = <String, bool>{};
  final createdParents = <String, _FileIdentity>{};
  final files = <_ReviewedFile>[];
  final _Journal journal;
  try {
    _assertStage(host, stage);
    final stageIdentity = host.inspect(stage)!.identity;
    for (final parent in missingParents) {
      final name = 'directory-${createdParents.length}';
      host.createDirectory(name, stage: stage, mode: 0x1ed);
      createdArtifacts[name] = true;
      createdParents[parent] = host.inspect('$stage/$name')!.identity;
    }
    for (final file in prepared) {
      _FileIdentity? candidate;
      if (file.before != file.after) {
        final name = 'file-${files.length}';
        host.createFile(
          '$stage/$name',
          file.content,
          mode: file.mode,
          preserveMode: file.original != null,
        );
        createdArtifacts[name] = false;
        candidate = host.inspect('$stage/$name')!.identity;
      }
      files.add((
        path: file.path,
        before: file.before,
        original: file.original,
        after: file.after,
        candidate: candidate,
      ));
    }
    files.addAll(removals);
    journal = (
      stage: stageIdentity,
      files: files,
      existingParents: existingParents,
      createdParents: createdParents,
    );
    host.createFile(
      '$stage/$_journalTemporary',
      _encodeJournal(id, host.rootIdentity, journal),
    );
    createdArtifacts[_journalTemporary] = false;
    host.move('$stage/$_journalTemporary', '$stage/$_journalName');
  } catch (error) {
    try {
      _assertStage(host, stage);
      for (final MapEntry(:key, :value) in createdArtifacts.entries) {
        host.removePrivate(key, stage: stage, directory: value);
      }
      host.removePrivate(stage, directory: true);
    } catch (_) {
      throw _reviewedConflict(
        stage,
        'Preparation failed. Inspect the incomplete private stage for $id. $error',
      );
    }
    throw _reviewedConflict(
      stage,
      'Preparation failed before publication. $error',
    );
  }

  var activePath = stage;
  try {
    await checkpoint?.call(ReviewedTransactionPhase.afterPreparation, null);
    var directoryIndex = 0;
    for (final parent in journal.createdParents.keys) {
      activePath = parent;
      _assertStage(host, stage, journal.stage);
      _checkParents(host, parent, journal);
      await host.movePinned(
        _directorySlot(stage, directoryIndex++),
        parent,
        sourceParent: journal.stage,
        destinationParent: _parentIdentity(host, parent, journal),
      );
    }
    for (var index = 0; index < files.length; index++) {
      final file = files[index];
      activePath = file.path;
      _assertStage(host, stage, journal.stage);
      _checkParents(host, file.path, journal);
      if (_fileImage(host, file.path) != _originalImage(file)) {
        throw _reviewedConflict(file.path, 'Destination changed since review.');
      }
      final slot = _slot(stage, index);
      if (file.after == null) {
        await _captureRemoval(host, stage, journal, file, slot, checkpoint);
        await checkpoint?.call(
          ReviewedTransactionPhase.afterPublish,
          file.path,
        );
        continue;
      }
      if (file.candidate == null) continue;
      await host.movePinned(
        slot,
        file.path,
        sourceParent: journal.stage,
        destinationParent: _parentIdentity(host, file.path, journal),
        exchange: file.before != null,
        before: () async {
          await checkpoint?.call(
            ReviewedTransactionPhase.beforePublish,
            file.path,
          );
          _assertStage(host, stage, journal.stage);
          _checkParents(host, file.path, journal);
          if (_fileImage(host, slot) !=
              (hash: file.after, identity: file.candidate!)) {
            throw _reviewedConflict(
              file.path,
              'Private staged output changed.',
            );
          }
        },
        atNativeBoundary: checkpoint == null
            ? null
            : () => checkpoint(
                ReviewedTransactionPhase.beforeNativePublish,
                file.path,
              ),
      );
      if (file.original != null &&
          _fileImage(host, slot) != _originalImage(file)) {
        throw _reviewedConflict(
          file.path,
          'A competing save was displaced and retained at "$slot".',
        );
      }
      await checkpoint?.call(ReviewedTransactionPhase.afterPublish, file.path);
    }
    _assertStage(host, stage, journal.stage);
    for (var index = 0; index < files.length; index++) {
      final file = files[index];
      activePath = file.path;
      _checkParents(host, file.path, journal);
      if (file.after == null) {
        _checkCapturedRemoval(host, file, _slot(stage, index));
        continue;
      }
      final image = _fileImage(host, file.path);
      if (image !=
          (hash: file.after, identity: file.candidate ?? file.original!)) {
        throw _reviewedConflict(
          file.path,
          'Destination changed before commit.',
        );
      }
      if (file.candidate != null &&
          file.original != null &&
          _fileImage(host, _slot(stage, index)) != _originalImage(file)) {
        throw _reviewedConflict(
          file.path,
          'Displaced preimage changed before commit.',
        );
      }
    }
    _checkWitnesses(host, witnesses);
    recheckWorkspaceResolution?.call();
    activePath = stage;
    _writeSettlement(host, stage, id, journal, _committed);
  } catch (error) {
    if (error is _PinnedAncestryChanged) {
      throw TransactionException(
        'Recovery pending for $id. A pinned directory moved during publication. '
        'Locate the original project and restore the reviewed parent paths before explicit recovery.',
        conflicts: _conflictsOf(error, activePath),
      );
    }
    try {
      host.assertRoot();
    } on FileSystemException catch (movedRoot) {
      throw TransactionException(
        'The project directory moved. Locate the original directory and recover transaction $id there. $movedRoot',
        conflicts: _conflictsOf(error, activePath),
      );
    }
    final rollback = await _undoReviewed(host, stage, journal, checkpoint);
    if (rollback.isEmpty) {
      try {
        _writeSettlement(host, stage, id, journal, _undone);
        await _cleanupReviewed(
          host,
          stage,
          id,
          journal,
          marker: _undone,
          checkpoint: checkpoint,
        );
      } catch (cleanupError) {
        throw TransactionException(
          'Reviewed transaction rolled back. Private cleanup is pending for $id. $error\n$cleanupError',
          conflicts: [
            ..._conflictsOf(error, activePath),
            ..._conflictsOf(cleanupError, stage),
          ],
          rolledBack: true,
        );
      }
    }
    throw TransactionException(
      rollback.isEmpty
          ? 'Reviewed transaction rolled back. $error'
          : 'Recovery pending for $id. $error\n${rollback.join('\n')}',
      conflicts: [..._conflictsOf(error, activePath), ...rollback],
      rolledBack: rollback.isEmpty,
    );
  }

  try {
    await checkpoint?.call(ReviewedTransactionPhase.afterCommit, null);
    await _cleanupReviewed(
      host,
      stage,
      id,
      journal,
      marker: _committed,
      checkpoint: checkpoint,
    );
  } catch (error) {
    throw _settlementFailure(stage, id, true, error);
  }
  return _result(journal, committed: true);
}

Future<void> _captureRemoval(
  _HostFilePublication host,
  String stage,
  _Journal journal,
  _ReviewedFile file,
  String slot,
  ReviewedTransactionCheckpoint? checkpoint,
) async {
  await host.movePinned(
    file.path,
    slot,
    sourceParent: _parentIdentity(host, file.path, journal),
    destinationParent: journal.stage,
    before: () async {
      await checkpoint?.call(ReviewedTransactionPhase.beforePublish, file.path);
      _assertStage(host, stage, journal.stage);
      _checkParents(host, file.path, journal);
      if (host.inspect(slot) != null) {
        throw _reviewedConflict(
          file.path,
          'Removal slot "$slot" already exists.',
        );
      }
      if (_fileImage(host, file.path) != _originalImage(file)) {
        throw _reviewedConflict(
          file.path,
          'Removal target changed before capture.',
        );
      }
    },
    atNativeBoundary: checkpoint == null
        ? null
        : () => checkpoint(
            ReviewedTransactionPhase.beforeNativePublish,
            file.path,
          ),
  );
  _checkCapturedRemoval(host, file, slot);
}

void _checkCapturedRemoval(
  _HostFilePublication host,
  _ReviewedFile file,
  String slot,
) {
  if (_fileImage(host, slot) != _originalImage(file)) {
    throw _reviewedConflict(
      file.path,
      'Captured a changed removal target. Inspect the retained version at "$slot".',
    );
  }
  if (host.inspect(file.path) != null) {
    throw _reviewedConflict(
      file.path,
      'Removal target was recreated. The captured version remains at "$slot".',
    );
  }
}

Future<void> _restoreRemoval(
  _HostFilePublication host,
  String stage,
  _Journal journal,
  _ReviewedFile file,
  String slot,
  ReviewedTransactionCheckpoint? checkpoint,
) async {
  _checkParents(host, file.path, journal);
  final original = _originalImage(file);
  final captured = _fileImage(host, slot);
  if (captured == null) {
    // An atomic capture has either never run or already been reversed.
    if (_fileImage(host, file.path) == original) return;
  } else if (captured == original && host.inspect(file.path) == null) {
    await host.movePinned(
      slot,
      file.path,
      sourceParent: journal.stage,
      destinationParent: _parentIdentity(host, file.path, journal),
      before: () async {
        await checkpoint?.call(
          ReviewedTransactionPhase.beforeRollback,
          file.path,
        );
        _assertStage(host, stage, journal.stage);
        _checkParents(host, file.path, journal);
        if (_fileImage(host, slot) != original) {
          throw _reviewedConflict(
            file.path,
            'Captured removal version changed at "$slot".',
          );
        }
      },
    );
    if (host.inspect(slot) == null && _fileImage(host, file.path) == original) {
      return;
    }
  }
  throw _reviewedConflict(
    file.path,
    'Could not restore the exact reviewed version into an absent destination. Inspect "$slot" and the destination.',
  );
}

Future<List<FileConflict>> _undoReviewed(
  _HostFilePublication host,
  String stage,
  _Journal journal,
  ReviewedTransactionCheckpoint? checkpoint,
) async {
  final conflicts = <FileConflict>[];
  for (var index = journal.files.length - 1; index >= 0; index--) {
    final file = journal.files[index];
    final candidate = file.candidate;
    if (candidate == null && file.after != null) continue;
    final slot = _slot(stage, index);
    try {
      _assertStage(host, stage, journal.stage);
      if (file.after == null) {
        await _restoreRemoval(host, stage, journal, file, slot, checkpoint);
        continue;
      }
      final saved = host.inspect(slot);
      if (saved?.identity == candidate) {
        if (_fileImage(host, slot)?.hash != file.after) {
          throw _reviewedConflict(
            file.path,
            'Staged bytes changed at "$slot". Preserve the recovery record.',
          );
        }
        continue;
      }
      _checkParents(host, file.path, journal);
      if (_fileImage(host, file.path) !=
          (hash: file.after, identity: candidate)) {
        throw _reviewedConflict(
          file.path,
          'Destination changed; any displaced bytes are retained at "$slot".',
        );
      }
      if ((file.before == null) != (saved == null)) {
        throw _reviewedConflict(file.path, 'Unexpected recovery slot "$slot".');
      }
      // Capture or exchange via the exact named directory. Capture keeps a
      // save that raced the ownership check recoverable in the private slot.
      await host.movePinned(
        saved == null ? file.path : slot,
        saved == null ? slot : file.path,
        sourceParent: saved == null
            ? _parentIdentity(host, file.path, journal)
            : journal.stage,
        destinationParent: saved == null
            ? journal.stage
            : _parentIdentity(host, file.path, journal),
        exchange: saved != null,
        before: () async {
          await checkpoint?.call(
            ReviewedTransactionPhase.beforeRollback,
            file.path,
          );
          _assertStage(host, stage, journal.stage);
          _checkParents(host, file.path, journal);
          if (host.inspect(slot) != saved) {
            throw _reviewedConflict(
              file.path,
              'Displaced object changed at "$slot".',
            );
          }
        },
      );
      if (_fileImage(host, slot) != (hash: file.after, identity: candidate)) {
        throw _reviewedConflict(
          file.path,
          'Rollback displaced a competing edit. Retained it at "$slot".',
        );
      }
    } catch (error) {
      if (error is _PinnedAncestryChanged) {
        conflicts.addAll(_conflictsOf(error, file.path));
        return conflicts;
      }
      conflicts.add(
        FileConflict(
          relativePath: file.path,
          reason: 'Inspect "$slot" and the destination before retrying. $error',
        ),
      );
    }
  }

  final directories = journal.createdParents.entries.toList();
  for (var index = directories.length - 1; index >= 0; index--) {
    final MapEntry(key: path, value: candidate) = directories[index];
    final slot = _directorySlot(stage, index);
    try {
      _assertStage(host, stage, journal.stage);
      if (host.inspect(slot)?.identity == candidate) continue;
      _checkParents(host, path, journal);
      final entry = host.inspect(path);
      if (entry?.identity != candidate) {
        throw _reviewedConflict(
          path,
          'Created directory changed; left the destination in place.',
        );
      }
      if (host.names(path).isNotEmpty) continue;
      await host.movePinned(
        path,
        slot,
        sourceParent: _parentIdentity(host, path, journal),
        destinationParent: journal.stage,
      );
      if (host.inspect(slot)?.identity != candidate ||
          host.names(slot).isNotEmpty) {
        try {
          await host.movePinned(
            slot,
            path,
            sourceParent: journal.stage,
            destinationParent: _parentIdentity(host, path, journal),
          );
        } on FileSystemException catch (_) {
          throw _reviewedConflict(
            path,
            'Directory changed during rollback and is preserved at "$slot".',
          );
        }
        throw _reviewedConflict(
          path,
          'Directory changed during rollback and is preserved at its original path.',
        );
      }
    } catch (error) {
      conflicts.addAll(_conflictsOf(error, path));
      if (error is _PinnedAncestryChanged) return conflicts;
    }
  }
  return conflicts;
}

_HostEntry? _inspectStateDirectory(_HostFilePublication host) {
  final state = host.inspect(_stateDirectory);
  if (state != null && state.mode & _typeMask != _directoryKind) {
    throw _reviewedConflict(
      _stateDirectory,
      'Expected the VF state directory.',
    );
  }
  return state;
}

void _writeSettlement(
  _HostFilePublication host,
  String stage,
  String id,
  _Journal journal,
  String marker,
) {
  _assertStage(host, stage, journal.stage);
  final temporary = '$stage/$_settlementTemporary';
  if (host.inspect(temporary) case final entry?) {
    if (entry.mode & _typeMask != _regularKind || entry.links != 1) {
      throw _reviewedConflict(
        stage,
        'Unexpected settlement artifact "$temporary".',
      );
    }
    host.removePrivate(
      _settlementTemporary,
      stage: stage,
      stageIdentity: journal.stage,
    );
  }
  host.createFile(temporary, [
    ...utf8.encode('$marker\n'),
    ..._encodeJournal(id, host.rootIdentity, journal),
  ]);
  host.move(temporary, '$stage/$marker');
}

Uint8List _readSettlement(
  _HostFilePublication host,
  String stage,
  String marker,
) {
  final bytes = host.readFile('$stage/$marker').bytes;
  final prefix = utf8.encode('$marker\n');
  if (bytes.length <= prefix.length ||
      !_sameBytes(bytes.sublist(0, prefix.length), prefix)) {
    throw _reviewedConflict(stage, 'Invalid recovery marker "$marker".');
  }
  return Uint8List.sublistView(bytes, prefix.length);
}

TransactionResult _result(_Journal journal, {required bool committed}) =>
    TransactionResult(
      writtenPaths: committed
          ? [
              for (final file in journal.files)
                if (file.after != null) file.path,
            ]
          : const [],
      removedPaths: committed
          ? [
              for (final file in journal.files)
                if (file.after == null) file.path,
            ]
          : const [],
      dryRun: false,
    );

TransactionException _settlementFailure(
  String stage,
  String id,
  bool committed,
  Object error,
) => TransactionException(
  '${committed ? 'Files committed' : 'Files rolled back'}. Private recovery cleanup is pending for $id. $error',
  conflicts: _conflictsOf(error, stage),
  rolledBack: !committed,
);

Future<TransactionResult> _recoverReviewed(
  _HostFilePublication host,
  String id,
  ReviewedTransactionCheckpoint? checkpoint,
) async {
  final stage = '$_stagePrefix$id';
  _assertStage(host, stage);
  final stageIdentity = host.inspect(stage)!.identity;
  final journalPath = '$stage/$_journalName';
  final journalExists = host.inspect(journalPath) != null;
  final committed = host.inspect('$stage/$_committed') != null;
  final undone = host.inspect('$stage/$_undone') != null;
  if (committed && undone) {
    throw _reviewedConflict(
      stage,
      'Conflicting settlement markers; inspect the retained stage.',
    );
  }
  final marker = committed ? _committed : (undone ? _undone : null);
  if (!journalExists && marker == null) {
    if (host.names(stage).isNotEmpty) {
      throw _reviewedConflict(
        stage,
        'The journal was not prepared or is missing. Inspect the private stage before retrying.',
      );
    }
    _assertStage(host, stage, stageIdentity);
    host.removePrivate(stage, directory: true);
    return const TransactionResult(
      writtenPaths: [],
      dryRun: false,
      discardedEmptyStage: true,
    );
  }
  final _Journal journal;
  try {
    final journalBytes = marker == null
        ? host.readFile(journalPath).bytes
        : _readSettlement(host, stage, marker);
    journal = _decodeJournal(
      journalBytes,
      id,
      host.rootIdentity,
      stageIdentity,
    );
  } on FormatException catch (error) {
    throw _reviewedConflict(stage, 'Invalid private journal. ${error.message}');
  }
  if (marker == null) {
    final conflicts = await _undoReviewed(host, stage, journal, checkpoint);
    if (conflicts.isNotEmpty) {
      throw TransactionException(
        'Recovery pending for $id.\n${conflicts.join('\n')}',
        conflicts: conflicts,
      );
    }
    _writeSettlement(host, stage, id, journal, _undone);
  }
  try {
    await _cleanupReviewed(
      host,
      stage,
      id,
      journal,
      marker: marker ?? _undone,
      checkpoint: checkpoint,
    );
  } catch (error) {
    throw _settlementFailure(stage, id, committed, error);
  }
  return _result(journal, committed: committed);
}

Future<void> _cleanupReviewed(
  _HostFilePublication host,
  String stage,
  String id,
  _Journal journal, {
  required String marker,
  required ReviewedTransactionCheckpoint? checkpoint,
}) async {
  _assertStage(host, stage, journal.stage);
  final names = host.names(stage).toSet();
  final receipt = _readSettlement(host, stage, marker);
  if (!names.remove(marker) ||
      !_sameBytes(receipt, _encodeJournal(id, host.rootIdentity, journal))) {
    throw _reviewedConflict(stage, 'Recovery metadata changed before cleanup.');
  }
  final hasJournal = names.remove(_journalName);
  if (hasJournal &&
      !_sameBytes(host.readFile('$stage/$_journalName').bytes, receipt)) {
    throw _reviewedConflict(
      stage,
      'The journal and settlement receipt disagree.',
    );
  }
  for (var index = 0; index < journal.files.length; index++) {
    final name = 'file-$index';
    final file = journal.files[index];
    final path = '$stage/$name';
    final identity = marker == _committed
        ? (file.candidate != null || file.after == null ? file.original : null)
        : file.candidate;
    final entry = names.remove(name) ? host.inspect(path) : null;
    if (entry?.identity != identity ||
        (entry != null &&
            (entry.mode & _typeMask != _regularKind || entry.links != 1))) {
      throw _reviewedConflict(
        file.path,
        'Unexpected retained file version at "$path".',
      );
    }
    // Keep the named inode even after settlement. An independent editor
    // may still hold it open and save after the transaction returns.
  }
  final directories = journal.createdParents.entries.toList();
  final emptyDirectories = <String>[];
  for (var index = 0; index < directories.length; index++) {
    final name = 'directory-$index';
    if (!names.remove(name)) continue;
    final path = '$stage/$name';
    if (host.inspect(path)?.identity != directories[index].value ||
        host.names(path).isNotEmpty) {
      throw _reviewedConflict(
        directories[index].key,
        'Preserved unexpected directory data at "$path".',
      );
    }
    emptyDirectories.add(name);
  }
  if (names.isNotEmpty) {
    throw _reviewedConflict(
      stage,
      'Unexpected recovery artifacts remain in "$stage".',
    );
  }
  for (final name in emptyDirectories) {
    host.removePrivate(
      name,
      stage: stage,
      stageIdentity: journal.stage,
      directory: true,
    );
  }
  if (hasJournal) {
    host.removePrivate(
      _journalName,
      stage: stage,
      stageIdentity: journal.stage,
    );
    await checkpoint?.call(ReviewedTransactionPhase.afterJournalCleanup, null);
  }
  _assertStage(host, stage, journal.stage);
  var state = _inspectStateDirectory(host);
  if (state == null) {
    host.createDirectory(_stateDirectory, mode: 0x1c0);
    state = _inspectStateDirectory(host);
  }
  if (state == null) {
    throw _reviewedConflict(
      _stateDirectory,
      'The VF state directory moved before archiving.',
    );
  }
  // Atomically retire the active record while keeping its settlement receipt
  // and inode versions named under the project's ignored VF state directory.
  final archive = '$_stateDirectory/$_retainedPrefix$id-${journal.stage.inode}';
  await host.movePinned(
    stage,
    archive,
    sourceParent: host.rootIdentity,
    destinationParent: state.identity,
  );
}
