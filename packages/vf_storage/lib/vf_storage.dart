export 'src/sqlite_fenced_store_unavailable.dart'
    if (dart.library.ffi) 'src/sqlite_fenced_store.dart';
export 'src/indexeddb_fenced_store_unavailable.dart'
    if (dart.library.js_interop) 'src/indexeddb_fenced_store.dart';
export 'src/transactional_journal.dart';
export 'src/flutter_secure_storage_backend.dart';
export 'src/native_secure_storage_adapter.dart';
export 'src/preferences_adapter.dart';
export 'src/preferences_backend.dart';
export 'src/preferences_module.dart' show VfPreferencesModule;
export 'src/secure_storage_backend.dart';
export 'src/secure_storage_module.dart' show VfSecureStorageModule;
export 'src/session_credential_store.dart';

export 'src/shared_preferences_async_backend.dart';
export 'src/storage_diagnostics.dart';
export 'src/storage_error_codes.dart';
export 'src/storage_namespace.dart';
export 'src/storage_serializer.dart';

/// Package name used by the workspace skeleton.
const String vfStoragePackageName = 'vf_storage';
