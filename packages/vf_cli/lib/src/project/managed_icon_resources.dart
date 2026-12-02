import 'dart:convert';
import 'dart:io';

const _androidResourceRoot = 'android/app/src/main/res';
const _iosAssetRoot = 'ios/Runner/Assets.xcassets';
const _maxDirectoryEntries = 1024;
const _maxInventoryEntries = 8192;
const _maxIconSlots = 1024;
const _maxWitnesses = 256;

final _androidReference = RegExp(
  r'^@(mipmap|drawable)/([a-z][a-z0-9_]{0,62})$',
);
final _androidDirectory = RegExp(
  r'^(mipmap|drawable)(?:-(?:[a-z0-9]+|b(?:\+[a-z0-9]+)+))*$',
);
const _androidExtensions = [
  '.9.png',
  '.png',
  '.webp',
  '.jpg',
  '.jpeg',
  '.gif',
  '.xml',
];
final _iosReference = RegExp(r'^[A-Za-z][A-Za-z0-9_-]{0,62}$');
final _unsafeFilenameCharacter = RegExp(r'[/\\:<>"|?*\x00-\x1f\x7f]');

typedef _DirectoryEntries = Map<String, List<FileSystemEntity>>;

/// Selects existing icon files for a managed native environment edit.
///
/// Every returned path is exact, project-relative, and passed through
/// [readReviewedBytes]. The callback supplies bounded reads and lets its caller
/// record byte preimages. A null read means the path could not be witnessed.
/// The caller supplies the project root. Paths within it are checked without
/// following symbolic links.
/// This selection checks resource presence without decoding or packaging images.
/// Invalid, missing, or ambiguous resources throw [FormatException].
Set<String> inspectManagedIconResources({
  required Directory projectRoot,
  required Set<String> androidIcons,
  required Set<String> iosIcons,
  required List<int>? Function(String relativePath) readReviewedBytes,
}) {
  if (androidIcons.isEmpty && iosIcons.isEmpty) return const {};
  if (androidIcons.length + iosIcons.length > _maxWitnesses) {
    throw const FormatException('Too many managed icon references to review.');
  }
  final androidNames = <String, Set<String>>{};
  for (final reference in androidIcons.toList()..sort()) {
    final match = _androidReference.matchAsPrefix(reference);
    if (match == null || match.end != reference.length) {
      throw const FormatException(
        'Use an Android icon reference of the form @mipmap/name or @drawable/name.',
      );
    }
    androidNames.putIfAbsent(match[1]!, () => {}).add(match[2]!);
  }
  final iosNames = iosIcons.toList()..sort();
  for (final name in iosNames) {
    if (_iosReference.matchAsPrefix(name)?.end != name.length) {
      throw const FormatException(
        'Use an iOS app icon set name without a path or extension.',
      );
    }
  }

  final inspection = _IconResourceInspection(projectRoot, readReviewedBytes);
  if (androidNames.isNotEmpty) inspection.inspectAndroid(androidNames);
  if (iosNames.isNotEmpty) inspection.inspectIos(iosNames);
  return Set.unmodifiable(inspection.witnesses.toList()..sort());
}

final class _IconResourceInspection {
  _IconResourceInspection(Directory root, this._readReviewedBytes)
    : _root = _absoluteRoot(root);

  final Directory _root;
  final List<int>? Function(String relativePath) _readReviewedBytes;
  final witnesses = <String>{};
  final _inventories = <String, _DirectoryEntries>{};
  var _inventoryCount = 0;

  void inspectAndroid(Map<String, Set<String>> namesByType) {
    final res = _directoryAt(_androidResourceRoot);
    final directories = _inventory(_androidResourceRoot, res);
    final directoryKeys = directories.keys.toList()..sort();
    final found = <String>{};
    final paths = <String>{};
    for (final key in directoryKeys) {
      final match = _androidDirectory.matchAsPrefix(key);
      if (match == null || match.end != key.length) continue;
      final type = match[1]!;
      final names = namesByType[type];
      if (names == null) continue;

      final directoryName = _leaf(directories[key]!.first);
      if (!directoryName.startsWith(type)) {
        throw FormatException(
          'Use the exact Android resource type in "$directoryName".',
        );
      }
      final resourcePath = '$_androidResourceRoot/$directoryName';
      final directory = _requiredEntry(
        directories,
        parent: _androidResourceRoot,
        name: directoryName,
        type: FileSystemEntityType.directory,
      );
      final candidates = _inventory(resourcePath, Directory(directory.path));
      for (final name in names) {
        final path = _androidFile(candidates, resourcePath, name);
        if (path == null) continue;
        _checkWitnessCount(paths.length + 1);
        paths.add(path);
        found.add('@$type/$name');
      }
    }
    for (final MapEntry(key: type, value: names) in namesByType.entries) {
      for (final name in names) {
        if (!found.contains('@$type/$name')) {
          throw FormatException(
            'Missing Android icon "@$type/$name". Add it under "$_androidResourceRoot".',
          );
        }
      }
    }
    for (final path in paths.toList()..sort()) {
      _readWitness(path);
    }
  }

  String? _androidFile(
    _DirectoryEntries inventory,
    String parent,
    String name,
  ) {
    String? found;
    for (final extension in _androidExtensions) {
      final leaf = '$name$extension';
      if (!inventory.containsKey(leaf)) continue;
      _requiredEntry(
        inventory,
        parent: parent,
        name: leaf,
        type: FileSystemEntityType.file,
      );
      if (found != null) {
        throw FormatException(
          'Multiple files define Android icon "$name" in "$parent".',
        );
      }
      found = '$parent/$leaf';
    }
    return found;
  }

  void inspectIos(List<String> names) {
    final assets = _directoryAt(_iosAssetRoot);
    final sets = _inventory(_iosAssetRoot, assets);
    for (final name in names) {
      final setName = '$name.appiconset';
      final setPath = '$_iosAssetRoot/$setName';
      final directory = _requiredEntry(
        sets,
        parent: _iosAssetRoot,
        name: setName,
        type: FileSystemEntityType.directory,
      );
      final files = _inventory(setPath, Directory(directory.path));
      const manifestName = 'Contents.json';
      final manifestPath = '$setPath/$manifestName';
      _requiredEntry(
        files,
        parent: setPath,
        name: manifestName,
        type: FileSystemEntityType.file,
      );
      final filenames = _iosFilenames(_readWitness(manifestPath), manifestPath);
      _checkWitnessCount(witnesses.length + filenames.length);
      for (final filename in filenames) {
        _requiredEntry(
          files,
          parent: setPath,
          name: filename,
          type: FileSystemEntityType.file,
        );
        _readWitness('$setPath/$filename');
      }
    }
  }

  Directory _directoryAt(String path) {
    var directory = _root;
    var parent = '';
    for (final name in path.split('/')) {
      final child = _requiredEntry(
        _inventory(parent, directory),
        parent: parent,
        name: name,
        type: FileSystemEntityType.directory,
      );
      directory = Directory(child.path);
      parent = _relativeChild(parent, name);
    }
    return directory;
  }

  _DirectoryEntries _inventory(String path, Directory directory) {
    return _inventories.putIfAbsent(path, () {
      final label = path.isEmpty ? 'the project root' : '"$path"';
      if (FileSystemEntity.typeSync(directory.path, followLinks: false) !=
          FileSystemEntityType.directory) {
        throw FormatException(
          'Expected a directory without symbolic links at $label.',
        );
      }
      final List<FileSystemEntity> entries;
      try {
        entries = directory.listSync(followLinks: false);
      } on FileSystemException {
        throw FormatException('Cannot list $label. Check project access.');
      }
      _inventoryCount += entries.length;
      if (entries.length > _maxDirectoryEntries ||
          _inventoryCount > _maxInventoryEntries) {
        throw FormatException(
          'Managed icon inventory exceeds the entry limit at $label.',
        );
      }
      final byName = <String, List<FileSystemEntity>>{};
      for (final entry in entries) {
        byName.putIfAbsent(_leaf(entry).toLowerCase(), () => []).add(entry);
      }
      return byName;
    });
  }

  List<int> _readWitness(String path) {
    _checkWitnessCount(witnesses.length + 1);
    final bytes = _readReviewedBytes(path);
    if (bytes == null) {
      throw FormatException('Cannot review icon file "$path".');
    }
    witnesses.add(path);
    return bytes;
  }
}

List<String> _iosFilenames(List<int> bytes, String path) {
  final Object? contents;
  var extraProperties = 0;
  try {
    contents = jsonDecode(
      utf8.decode(bytes),
      reviver: (key, value) {
        // Count parsed properties before the decoder folds duplicate keys.
        if (key is String) extraProperties++;
        if (value is Map<String, Object?>) extraProperties -= value.length;
        return value;
      },
    );
  } on FormatException {
    throw FormatException('Expected valid UTF-8 JSON in "$path".');
  }
  if (extraProperties != 0) {
    throw FormatException('Remove duplicate JSON keys from "$path".');
  }
  final images = contents is Map<String, Object?> ? contents['images'] : null;
  if (images is! List<Object?> || images.length > _maxIconSlots) {
    throw FormatException(
      'Expected an images array of at most $_maxIconSlots entries in "$path".',
    );
  }
  final filenames = <String>{};
  for (final image in images) {
    if (image is! Map<String, Object?>) {
      throw FormatException(
        'Expected each image entry in "$path" to be an object.',
      );
    }
    if (!image.containsKey('filename')) continue;
    final filename = image['filename'];
    if (filename is! String ||
        filename.isEmpty ||
        filename.length > 255 ||
        filename != filename.trim() ||
        filename.endsWith('.') ||
        filename.toLowerCase() == 'contents.json' ||
        _unsafeFilenameCharacter.hasMatch(filename)) {
      throw FormatException(
        'Use a single asset filename in each assigned image entry in "$path".',
      );
    }
    filenames.add(filename);
  }
  if (filenames.isEmpty) {
    throw FormatException('Assign at least one icon image in "$path".');
  }
  return filenames.toList()..sort();
}

FileSystemEntity _requiredEntry(
  _DirectoryEntries inventory, {
  required String parent,
  required String name,
  required FileSystemEntityType type,
}) {
  final path = _relativeChild(parent, name);
  final entries = inventory[name.toLowerCase()];
  if (entries == null) {
    throw FormatException('Missing icon resource path "$path".');
  }
  if (entries.length != 1 || _leaf(entries.single) != name) {
    throw FormatException(
      'Use the exact path spelling for icon resource "$path" without case aliases.',
    );
  }
  final entry = entries.single;
  if (FileSystemEntity.typeSync(entry.path, followLinks: false) != type) {
    final kind = type == FileSystemEntityType.file
        ? 'regular file'
        : 'directory';
    throw FormatException(
      'Expected a $kind without symbolic links at "$path".',
    );
  }
  return entry;
}

String _leaf(FileSystemEntity entry) =>
    entry.path.split(Platform.pathSeparator).last;

String _relativeChild(String parent, String name) =>
    parent.isEmpty ? name : '$parent/$name';

Directory _absoluteRoot(Directory root) {
  final path = root.absolute.uri.normalizePath().toFilePath();
  // A trailing separator can dereference a directory link on a no-follow stat.
  final suffix = RegExp(Platform.isWindows ? r'[/\\]+$' : r'/+$');
  final trimmed = path.replaceFirst(suffix, '');
  if (trimmed.isEmpty || (Platform.isWindows && trimmed.endsWith(':'))) {
    return Directory(path);
  }
  return Directory(trimmed);
}

void _checkWitnessCount(int count) {
  if (count > _maxWitnesses) {
    throw const FormatException(
      'Managed icon resources exceed the reviewed file limit.',
    );
  }
}
