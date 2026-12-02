import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import '../../generator.dart';
import 'extension_bundle.dart';

/// Canonical tracked selected template snapshot file at the project root.
const String selectedTemplateSnapshotPath = 'vf.template.json';

/// Canonical project-relative directory for installed generator descriptors.
const String installedGeneratorsDir = '.vf/generators';

/// Canonical project-relative directory for installed template descriptors.
const String installedTemplatesDir = '.vf/templates';

/// Canonical project-relative directory for staged runtime extension packages.
const String stagedRuntimeExtensionsDir = 'vf_extensions';

/// Canonical path helpers for reviewed extension storage.
String installedGeneratorYamlPath(String id) =>
    '$installedGeneratorsDir/$id.yaml';
String installedGeneratorJsonPath(String id) =>
    '$installedGeneratorsDir/$id.json';
String installedTemplateJsonPath(String id) =>
    '$installedTemplatesDir/$id.json';
String stagedRuntimeExtensionRoot(String id) =>
    '$stagedRuntimeExtensionsDir/$id';

/// Verified inert extension bundle read from a local source without mutating disk.
final class ExtensionSource {
  const ExtensionSource({
    required this.bundle,
    required this.rawSha256,
    required this.legacyGenerator,
    required this.canonicalPath,
    required this.pinned,
  });

  final ExtensionBundle bundle;
  final String rawSha256;
  final bool legacyGenerator;
  final String canonicalPath;
  final bool pinned;
}

/// Parses an explicit `sha256:<64-lowercase-hex>@<local-path>` or `<local-path>` source.
({String? sha256, String path}) parseExtensionSourceSpec(String source) {
  if (source.isEmpty ||
      source.trim() != source ||
      source.contains('\u0000') ||
      _controlChars.hasMatch(source)) {
    throw const FormatException('Supply a valid local extension source path.');
  }
  String? expectedSha256;
  var localPath = source;
  if (_remoteScheme.hasMatch(source) || _scpRemote.hasMatch(source)) {
    throw const FormatException(
      'Remote extension sources are not supported. Supply a local path or sha256:<digest>@<local-path>.',
    );
  }
  if (_pinAlgorithmPrefix.hasMatch(source) &&
      !_windowsDrivePrefix.hasMatch(source)) {
    if (!source.startsWith('sha256:')) {
      throw const FormatException(
        'Use sha256:<64-lowercase-hex>@<local-path> for pinned artifacts.',
      );
    }
    final atIndex = source.indexOf('@');
    if (atIndex <= 7 || atIndex == source.length - 1) {
      throw const FormatException(
        'Use sha256:<64-lowercase-hex>@<local-path> for pinned artifacts.',
      );
    }
    final digest = source.substring(7, atIndex);
    if (_sha256Pattern.stringMatch(digest) != digest) {
      throw const FormatException(
        'Pinned artifact digest must be 64 lowercase hexadecimal characters.',
      );
    }
    expectedSha256 = digest;
    localPath = source.substring(atIndex + 1);
  }
  if (localPath.isEmpty ||
      localPath.trim() != localPath ||
      _remoteScheme.hasMatch(localPath) ||
      _scpRemote.hasMatch(localPath)) {
    throw const FormatException(
      'Remote extension sources are not supported. Supply a local path or sha256:<digest>@<local-path>.',
    );
  }
  return (sha256: expectedSha256, path: localPath);
}

/// Formats a canonical pinned local source reference.
String formatPinnedExtensionSource(String digest, String path) {
  if (_sha256Pattern.stringMatch(digest) != digest || path.isEmpty) {
    throw const FormatException(
      'Use a 64-character lowercase SHA-256 digest and nonempty local path.',
    );
  }
  return 'sha256:$digest@$path';
}

/// Reads and verifies an inert extension source relative to [root] (or absolute).
///
/// Re-reads exact bytes on every invocation, verifies no-symlink and exact-case
/// paths, verifies any `sha256:<hex>@<path>` pin against raw bytes before parsing,
/// and enforces [kinds]. Never writes, fetches remotely, or executes code.
ExtensionSource readExtensionSource(
  Directory root,
  String source, {
  required Set<ExtensionKind> kinds,
}) {
  if (kinds.isEmpty) {
    throw const FormatException('Specify at least one allowed extension kind.');
  }
  final parsed = parseExtensionSourceSpec(source);
  final canonicalRoot = _canonicalRegularDirectory(root);
  final resolved = _resolveVerifiedLocalTarget(canonicalRoot, parsed.path);
  final ({File file, bool legacyYaml}) target;
  if (resolved.isDirectory) {
    target = _selectDirectoryDescriptor(Directory(resolved.path), kinds);
  } else {
    target = _selectFileDescriptor(File(resolved.path), kinds);
  }
  final maxBytes = target.legacyYaml
      ? generatorDescriptorMaxBytes
      : extensionBundleMaxBytes;
  final rawBytes = _readBoundedRegularBytes(target.file, maxBytes);
  final actualSha256 = sha256.convert(rawBytes).toString();
  if (parsed.sha256 != null && actualSha256 != parsed.sha256) {
    throw FormatException(
      'Extension artifact digest mismatch: expected ${parsed.sha256}, got $actualSha256.',
    );
  }
  final text = _decodeStrictUtf8(rawBytes, target.file.path);
  if (target.legacyYaml) {
    final recipe = GeneratorRecipe.parse(text);
    final bundle = ExtensionBundle.fromLegacyGenerator(recipe, text);
    return ExtensionSource(
      bundle: bundle,
      rawSha256: actualSha256,
      legacyGenerator: true,
      canonicalPath: target.file.path,
      pinned: parsed.sha256 != null,
    );
  }
  final bundle = ExtensionBundle.parse(text);
  if (!kinds.contains(bundle.kind)) {
    throw FormatException(
      'Extension "${bundle.id}" has kind "${bundle.kind.name}", which is not accepted here (expected: ${kinds.map((k) => k.name).join(', ')}).',
    );
  }
  return ExtensionSource(
    bundle: bundle,
    rawSha256: actualSha256,
    legacyGenerator: false,
    canonicalPath: target.file.path,
    pinned: parsed.sha256 != null,
  );
}

/// Verifies a project-relative path below [root] has zero symlinks and exact case.
({String path, bool exists}) verifyRegularProjectPath(
  Directory root,
  String relativePath, {
  bool isDirectory = false,
}) {
  if (relativePath.isEmpty ||
      relativePath.startsWith('/') ||
      relativePath.endsWith('/') ||
      relativePath.contains(r'\') ||
      relativePath.contains('\u0000')) {
    throw FormatException('Unsafe project path "$relativePath".');
  }
  final canonicalRoot = _canonicalRegularDirectory(root);
  final parts = relativePath.split('/');
  var parent = canonicalRoot;
  for (var index = 0; index < parts.length; index++) {
    final part = parts[index];
    if (part.isEmpty || part == '.' || part == '..') {
      throw FormatException('Unsafe project path "$relativePath".');
    }
    _assertExactCaseInDirectory(
      parent,
      part,
      relativePath,
      requirePresent: false,
    );
    final child = '${parent.path}${Platform.pathSeparator}$part';
    final kind = FileSystemEntity.typeSync(child, followLinks: false);
    if (kind == FileSystemEntityType.notFound) {
      return (path: _joinPath(canonicalRoot.path, parts), exists: false);
    }
    final isLast = index == parts.length - 1;
    final expected = isLast && !isDirectory
        ? FileSystemEntityType.file
        : FileSystemEntityType.directory;
    if (kind != expected) {
      throw FormatException(
        'Unsafe project path "$relativePath" at "$part". Use regular files and directories without symbolic links.',
      );
    }
    if (isLast) return (path: child, exists: true);
    parent = Directory(child);
  }
  throw FormatException('Unsafe project path "$relativePath".');
}

Directory _canonicalRegularDirectory(Directory directory) {
  final absolute = directory.absolute;
  final kind = FileSystemEntity.typeSync(absolute.path, followLinks: false);
  if (kind != FileSystemEntityType.directory) {
    throw const FormatException(
      'Choose an existing regular directory without symbolic links.',
    );
  }
  return Directory(absolute.resolveSymbolicLinksSync());
}

({String path, bool isDirectory}) _resolveVerifiedLocalTarget(
  Directory canonicalRoot,
  String rawPath,
) {
  if (rawPath.contains('\u0000') ||
      _controlChars.hasMatch(rawPath) ||
      (!Platform.isWindows && rawPath.contains(r'\'))) {
    throw FormatException('Unsafe local extension path "$rawPath".');
  }
  final normalized = rawPath.replaceAll(r'\', '/');
  final isAbsolute = _isAbsolutePath(normalized);
  final String startDir;
  final List<String> segments;
  if (isAbsolute) {
    final adjusted = _normalizeMacOsSystemAlias(normalized);
    final rootInfo = _splitAbsoluteRoot(adjusted);
    startDir = rootInfo.root;
    segments = rootInfo.segments;
  } else {
    startDir = canonicalRoot.path;
    segments = normalized.split('/').where((part) => part.isNotEmpty).toList();
  }
  if (segments.isEmpty) {
    final kind = FileSystemEntity.typeSync(startDir, followLinks: false);
    if (kind != FileSystemEntityType.directory) {
      throw FormatException(
        'Expected a regular local directory at "$rawPath".',
      );
    }
    return (path: startDir, isDirectory: true);
  }
  var current = Directory(startDir);
  for (var index = 0; index < segments.length; index++) {
    final segment = segments[index];
    final isLast = index == segments.length - 1;
    if (segment == '.') continue;
    if (segment == '..') {
      final parent = current.parent;
      if (parent.path == current.path) {
        throw FormatException(
          'Extension path escapes filesystem root: "$rawPath".',
        );
      }
      current = parent;
      continue;
    }
    final requireStrictListing =
        !isAbsolute || isLast || index == segments.length - 2;
    _assertExactCaseInDirectory(
      current,
      segment,
      rawPath,
      requirePresent: true,
      allowUnreadableAncestor: !requireStrictListing,
    );
    final nextPath = current.path == Platform.pathSeparator
        ? '${Platform.pathSeparator}$segment'
        : '${current.path}${Platform.pathSeparator}$segment';
    final kind = FileSystemEntity.typeSync(nextPath, followLinks: false);
    if (kind == FileSystemEntityType.notFound) {
      throw FormatException(
        'Local extension source does not exist: "$rawPath".',
      );
    }
    if (kind == FileSystemEntityType.link) {
      throw FormatException(
        'Symbolic links are not permitted in extension path "$rawPath" at "$segment".',
      );
    }
    if (!isLast) {
      if (kind != FileSystemEntityType.directory) {
        throw FormatException(
          'Expected a regular directory in extension path "$rawPath" at "$segment".',
        );
      }
      current = Directory(nextPath);
      continue;
    }
    if (kind == FileSystemEntityType.directory) {
      return (path: nextPath, isDirectory: true);
    }
    if (kind == FileSystemEntityType.file) {
      return (path: nextPath, isDirectory: false);
    }
    throw FormatException(
      'Expected a regular file or directory at "$rawPath".',
    );
  }
  return (path: current.path, isDirectory: true);
}

({File file, bool legacyYaml}) _selectDirectoryDescriptor(
  Directory directory,
  Set<ExtensionKind> kinds,
) {
  final bundlePresent = _checkExactRegularChild(directory, 'bundle.json');
  final yamlPresent = _checkExactRegularChild(directory, 'generator.yaml');
  if (bundlePresent && yamlPresent) {
    throw const FormatException(
      'Ambiguous extension directory: contains both bundle.json and generator.yaml.',
    );
  }
  if (bundlePresent) {
    return (
      file: File('${directory.path}${Platform.pathSeparator}bundle.json'),
      legacyYaml: false,
    );
  }
  if (yamlPresent) {
    if (!kinds.contains(ExtensionKind.generator)) {
      throw FormatException(
        'Found bare v1 generator.yaml, but expected ${kinds.map((k) => k.name).join(', ')} bundle.json.',
      );
    }
    return (
      file: File('${directory.path}${Platform.pathSeparator}generator.yaml'),
      legacyYaml: true,
    );
  }
  throw FormatException(
    'Extension directory must contain bundle.json${kinds.contains(ExtensionKind.generator) ? ' or generator.yaml' : ''}.',
  );
}

({File file, bool legacyYaml}) _selectFileDescriptor(
  File file,
  Set<ExtensionKind> kinds,
) {
  final name = _leafName(file.path);
  if (name.endsWith('.json')) {
    return (file: file, legacyYaml: false);
  }
  if (name.endsWith('.yaml')) {
    if (!kinds.contains(ExtensionKind.generator)) {
      throw FormatException(
        'Bare YAML generator "$name" is not accepted for ${kinds.map((k) => k.name).join(', ')}.',
      );
    }
    return (file: file, legacyYaml: true);
  }
  throw FormatException(
    'Unsupported extension file "$name". Supply bundle.json or a v1 .yaml generator descriptor.',
  );
}

bool _checkExactRegularChild(Directory directory, String fileName) {
  _assertExactCaseInDirectory(
    directory,
    fileName,
    '${directory.path}/$fileName',
    requirePresent: false,
  );
  final childPath = '${directory.path}${Platform.pathSeparator}$fileName';
  final kind = FileSystemEntity.typeSync(childPath, followLinks: false);
  if (kind == FileSystemEntityType.notFound) return false;
  if (kind != FileSystemEntityType.file) {
    throw FormatException(
      'Expected a regular file without symbolic links at "$fileName".',
    );
  }
  return true;
}

void _assertExactCaseInDirectory(
  Directory parent,
  String segment,
  String displayPath, {
  required bool requirePresent,
  bool allowUnreadableAncestor = false,
}) {
  final List<FileSystemEntity> entries;
  try {
    entries = parent.listSync(followLinks: false);
  } on FileSystemException {
    if (allowUnreadableAncestor) return;
    throw FormatException('Cannot inspect directory for "$displayPath".');
  }
  var exactMatch = false;
  final lowerTarget = segment.toLowerCase();
  for (final entry in entries) {
    final name = _leafName(entry.path);
    if (name == segment) {
      exactMatch = true;
    } else if (name.toLowerCase() == lowerTarget) {
      throw FormatException(
        'Case alias for "$displayPath" at "$segment" (found "$name"). Use the exact on-disk path.',
      );
    }
  }
  if (requirePresent && !exactMatch) {
    throw FormatException('Exact path "$displayPath" not found at "$segment".');
  }
}

List<int> _readBoundedRegularBytes(File file, int maxBytes) {
  if (FileSystemEntity.typeSync(file.path, followLinks: false) !=
      FileSystemEntityType.file) {
    throw FormatException(
      'Expected a regular local file without symbolic links at "${file.path}".',
    );
  }
  final handle = file.openSync();
  try {
    if (handle.lengthSync() > maxBytes) {
      throw FormatException(
        'Extension file "${file.path}" exceeds the $maxBytes-byte limit.',
      );
    }
    final bytes = handle.readSync(maxBytes + 1);
    if (bytes.length > maxBytes) {
      throw FormatException(
        'Extension file "${file.path}" exceeds the $maxBytes-byte limit.',
      );
    }
    return bytes;
  } finally {
    handle.closeSync();
  }
}

String _decodeStrictUtf8(List<int> bytes, String path) {
  if (bytes.length >= 3 &&
      bytes[0] == 0xef &&
      bytes[1] == 0xbb &&
      bytes[2] == 0xbf) {
    throw FormatException('Save "$path" as UTF-8 without a byte order mark.');
  }
  try {
    return utf8.decode(bytes);
  } on FormatException {
    throw FormatException('Expected valid UTF-8 in "$path".');
  }
}

bool _isAbsolutePath(String path) =>
    path.startsWith('/') ||
    (Platform.isWindows && RegExp(r'^[a-zA-Z]:/').hasMatch(path));

String _normalizeMacOsSystemAlias(String path) =>
    Platform.isMacOS && RegExp(r'^/(tmp|var)(/|$)').hasMatch(path)
    ? '/private$path'
    : path;

({String root, List<String> segments}) _splitAbsoluteRoot(String normalized) {
  if (Platform.isWindows && RegExp(r'^[a-zA-Z]:/').hasMatch(normalized)) {
    return (
      root: '${normalized.substring(0, 2)}${Platform.pathSeparator}',
      segments: normalized
          .substring(3)
          .split('/')
          .where((part) => part.isNotEmpty)
          .toList(),
    );
  }
  return (
    root: Platform.pathSeparator,
    segments: normalized.split('/').where((part) => part.isNotEmpty).toList(),
  );
}

String _joinPath(String root, List<String> parts) =>
    '$root${Platform.pathSeparator}${parts.join(Platform.pathSeparator)}';

String _leafName(String path) => path.split(Platform.pathSeparator).last;

final _sha256Pattern = RegExp(r'^[0-9a-f]{64}$');
final _pinAlgorithmPrefix = RegExp(r'^[a-zA-Z][a-zA-Z0-9_-]*:');
final _windowsDrivePrefix = RegExp(r'^[a-zA-Z]:[/\\]');
final _remoteScheme = RegExp(r'^[a-zA-Z][a-zA-Z0-9+.-]*://');
final _scpRemote = RegExp(r'^[a-zA-Z0-9._-]+@[a-zA-Z0-9._-]+:');
final _controlChars = RegExp(r'[\x00-\x1f\x7f]');
