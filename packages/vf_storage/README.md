# vf_storage

`vf_storage` provides namespace-isolated preferences and native secure storage
adapters implementing the portable `VfStorage` contract from `vf_contracts`. See
the [P4.5 implementation card](https://github.com/v-chat-sdk/v_cli_flutter/blob/main/docs/designs/v_cli_flutter/v_cli_flutter.md#detailed-implementation-plan).

## Usage

```dart
import 'package:vf_storage/vf_storage.dart';

final namespace = VfStorageNamespace(
  appId: 'com.example.app',
  environment: 'dev',
  namespace: 'settings',
);

final preferences = VfPreferencesAdapter(namespace: namespace);
await preferences.write('theme', 'dark');
final theme = await preferences.read('theme'); // 'dark'
await preferences.clear(); // clears only keys owned by `namespace`
preferences.close();

final secure = VfNativeSecureStorageAdapter(
  namespace: namespace.forSession('session-1'),
);
if (secure.isSupported) {
  await secure.write('refresh_token', 'secret-value');
  await secure.clear();
}
secure.close();
```

## Adapters and semantics

- **`VfStorageNamespace`**: Deterministically encodes `appId`, `environment`,
  `namespace`, and optional `sessionId` into a collision-resistant key prefix.
  Two apps or environments using the same custom `namespace` remain isolated.
  `VfStorageNamespace.fromConfig(VfValidatedConfig)` derives identity directly
  from validated runtime configuration.
- **`VfStorageSerializer`**: Encodes and decodes stable JSON-compatible values
  (`null`, `bool`, `int`, finite `double`, `String`, `List`, and
  `Map<String, Object?>`) in a versioned envelope with payload byte, nesting
  depth, collection entry, and cycle guards. Invalid inputs throw typed
  `VfFailure` errors without echoing sensitive payloads.
- **`VfPreferencesAdapter`**: Backed by `shared_preferences`'s
  `SharedPreferencesAsync` (`VfSharedPreferencesAsyncBackend`) with no global
  mutable state. `write(key, null)` removes `key`. `clear()` inspects backend
  keys and clears only keys owned by its `VfStorageNamespace`, leaving
  unrelated keys intact. `nativeClient` exposes the underlying
  `SharedPreferencesAsync` escape hatch when using the default backend.
- **`VfNativeSecureStorageAdapter`**: Backed by `flutter_secure_storage`
  (`VfFlutterSecureStorageBackend`) with non-shared Keychain defaults
  (`groupId: null`, `synchronizable: false`). Supported only on native mobile
  targets (`android`, `ios`). On Web and unsupported platforms, `isSupported` is
  `false`, `nativeClient` is `null`, and operations throw `VfFailure` with
  `VfStorageErrorCodes.unsupportedPlatform`. Browser preferences are never
  substituted for native secure storage. `clear()` deletes only namespace-owned
  keys individually and never calls global `deleteAll()`.

## Ownership, diagnostics, and privacy

- Both adapters are instance-owned with no global mutable state. Owners call
  `close()` on teardown; closing is idempotent and rejects subsequent
  operations with `VfStorageErrorCodes.closed`.
- `diagnosticSnapshot()` and optional `VfDiagnosticWriter` events record only
  allowlisted operational metadata (`adapter`, `appId`, `environment`,
  `namespace`, `hasSession`, `supported`, `closed`, `capabilities`, and
  operation/failure counts). Raw keys, stored values, session identifiers, and
  raw backend exception messages are never emitted.

## Session credential custody

`VfSessionCredentialStore` plugs into the session authority as its credential
participant. Construct it with the authority’s `VfFencedStore` and a qualified
`VfSessionCredentialBackend`. Use `read` and `write` with the active admission
issued by the authority and an app-defined, nonsecret slot name. The participant
reserves the exact opaque physical key in the durable store before a credential
write. The reservation contains key metadata only.

Keep the same backend custody domain through retirement and recovery. After
durable retirement, the backend proves that old writes cannot commit, or that
all earlier writes drained across process loss. It then deletes exact reserved
keys under the current writer. Partial or unconfirmed cleanup stays pending and
can retry the same recorded keys. Public credential access without an eligible
backend returns `session_credential_unavailable`.

The raw mobile plugin adapters support app-owned storage. Their installed
providers have yet to qualify for restart-safe session custody. Controlled tests
cover reservation ordering, stale writers, held replies, custody changes, and
partial purge. Production provider eligibility requires physical restart and
deletion evidence. [Credential verification card](https://github.com/v-chat-sdk/v_cli_flutter/blob/main/docs/designs/vf_ecosystem/implementation-plan.md#vf1-204--fence-credential-writes-and-physical-cleanup)

## Dependencies and verification

- Runtime dependencies: `flutter`, `vf_contracts`, `vf_flutter`,
  `shared_preferences: ^2.5.6`, and `flutter_secure_storage: ^11.2.0`.
- Unit tests (`test/storage_adapter_test.dart`, `test/storage_privacy_test.dart`,
  `test/fenced_credentials_test.dart`)
  verify injected backends, app/environment/session isolation, serialization
  limits and failures, Web capability enforcement, Keychain defaults, write
  failures, and diagnostic redaction.
- Real Android, iOS, and Web platform behavior is verified in P7.1. Broader
  storage adapters and migrations are Post-MVP.

## Ordinary fenced data

`openVfSqliteFencedStore` uses a dedicated app-owned native directory, WAL transactions, and an exclusive SQLite writer lock. A new writer epoch recovers an existing active namespace. Select SQLite linkage explicitly for the deployment target. The workspace uses the system SQLite library for the qualified macOS checks.

`openVfIndexedDbFencedStore` uses an origin-scoped database, strict-durability IndexedDB transactions, and a Web Lock. It fails closed when the browser cannot supply those capabilities. A browser may still evict or clear an origin's storage.

`VfTransactionalJournal` persists the replay base, receipts, attempt state, and a dispatcher claim under the same fenced authority. These stores carry ordinary data and opaque credential reservations. A real credential backend still requires separate provider qualification.
