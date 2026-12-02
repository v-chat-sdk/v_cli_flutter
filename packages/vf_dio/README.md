# vf_dio

The official Dio adapter is available through `package:vf_dio/vf_dio.dart`.
For the package-name migration, see [RFC 0008](https://github.com/v-chat-sdk/v_cli_flutter/blob/main/rfcs/0008-dio-package-name.md).

**Status:** P3.3 implemented and verified with injectable transport adapters. Real fixture endpoints and Web CORS checks belong to P3.4.

Classification: Replaceable feature / pure Dart. Planned work: P3.3 / P4.3.

P3.3 proves Dio `^5.11.1` request mapping, approved interceptors, scope/request cancellation, non-cooperative late-result suppression, and redacted failure/diagnostic metadata. Refresh and replay policies are Post-MVP (P4.3b). See the [Detailed Implementation](https://github.com/v-chat-sdk/v_cli_flutter/blob/main/docs/designs/v_cli_flutter/v_cli_flutter.md#detailed-implementation-plan).

## Responsibility

Dio adapter implementing `VfHttpClient`, sanitized typed networking errors (`VfFailure`), explicit `VfScope` ownership and per-request cancellation, and safe diagnostic metadata.

## Dependency boundary

`vf_core`, `vf_contracts`, `dio ^5.11.1`, and `http ^1.6.0` for authenticated browser transport. Pure Dart with no `dart:io`, Flutter, router, or cache/storage dependencies. Dio selects its native or Web (`BrowserHttpClientAdapter`) transport via conditional imports.

Follow ../../ARCHITECTURE.md. Do not add dependencies or change public contracts without coordinating with the lead agent.

## Public API

- `VfDioHttpClient`: Implements `VfHttpClient` with optional `VfScope` ownership, optional `ownerCancellation`, injectable `Dio` / `BaseOptions` / `Interceptor`s, optional `VfDiagnosticWriter`, and direct `dio` escape hatch.
- `VfDioHttpClient.withAdapter(...)`: Test-only factory for injecting a fake or controlled `HttpClientAdapter` without network I/O.
- `VfHttpRequestBinding`: Per-request cancellation and late-completion/late-error suppression guard.
- `VfHttpFailureMapper` and `VfHttpErrorCode`: Maps Dio and lifecycle failures into sanitized `VfFailure` values without exposing request/response bodies, headers, credentials, or URL tokens.

## Ownership, cancellation, and error policy

- Bind a client to a `VfScope` (`VfDioHttpClient(scope: scope)`) to cancel in-flight requests and fence new work on `scope.close()`, and dispose an internally created `Dio` instance on cleanup.
- An app-scoped singleton `VfDioHttpClient` can pass a route's `routeScope.cancellation` per request without affecting sibling routes or closing the shared client.
- Externally injected `Dio` instances are borrowed by default (`ownsDio: false`) and are not closed by `VfDioHttpClient.close()`.
- Pre-cancelled signals and closed owners reject synchronously before reaching Dio's adapter.
- Late successes and late errors from non-cooperative transports are suppressed once a request settles as cancelled.
- The default client sends without session refresh or replay. Diagnostics omit raw bodies and headers.

If Dio reports a format error while decoding a readable HTTP error response,
VF preserves the known `4xx` or `5xx` status and its HTTP failure code. A
malformed successful response produces `VfHttpErrorCode.decodeError` with the
observed status. The public failure contains sanitized status and origin
metadata.

## Acceptance tests

Completion acceptance includes single-session refresh and retry ownership, cancellation where supported, and suppression of late delivery across session reset. Reconcile using fresh account data after reset. An HTTP cancellation signal concerns client-side work and delivery. [Session reset decision](https://github.com/v-chat-sdk/v_cli_flutter/blob/main/docs/designs/vf_ecosystem/concepts_brief.md#account-switch-and-session-reset)

- [x] Fake/controlled adapter tests cover normal requests, interceptors, native Dio escape hatch, typed error mapping, redaction, pre-cancel, owner closure fencing, request-signal independence, and non-cooperative late success/error suppression.
- [ ] P3.4 verifies real HTTP fixture endpoints and Web CORS behavior.
- [ ] P4.3b covers Post-MVP token refresh and safe retry policies.

## Session HTTP

Opt in with a `VfSessionHttpRefresh` and `VfHttpAuthPolicy`. Bind each client to an explicit origin and share refresh only for the same authority and audience. The authority supplies the active credential revision and owns the fenced refresh commit. Retirement cancels dispatch and delivery, while a canceled caller drops only its own refresh wait.

Authenticated requests reject redirects. The browser transport uses Fetch with redirect refusal. Download progress supports known and unknown totals. Browser authenticated upload progress is unavailable through Fetch. Nonrepeatable requests need an explicit body factory before replay. Delivery certainty remains conservative when the server cannot prove rejection before execution.

### Browser timeout phases

Set the timeout values on the client's Dio `BaseOptions`. In the browser,
`connectTimeout` bounds the wait for response headers. With no positive
`connectTimeout`, a positive `receiveTimeout` bounds that header wait for
authenticated Fetch. After headers arrive, Dio applies `receiveTimeout`
while consuming the Fetch response body. Ordinary Dio Web requests use
XHR's progress timer and combined connection and receive budget.

VF reports a timeout as `VfFailure` with code `http_timeout` and a bounded
`dioType` of `connectionTimeout` or `receiveTimeout` for these phases.
The Chrome fixture checks both transports against held headers and a stalled
response body, with a fast response as a control. Its authenticated cases
also check explicit cancellation and redirect refusal.

From the workspace root, compile the browser fixture to a scratch directory
and start its loopback server.

```sh
vf_timeout_fixture_dir="$(mktemp -d)"
dart compile js --packages=.dart_tool/package_config.json \
  -o "$vf_timeout_fixture_dir/timeout.js" packages/vf_dio/test/web_timeout_browser.dart
node packages/vf_dio/test/support/web_timeout_server.cjs "$vf_timeout_fixture_dir/timeout.js"
```

Open the printed loopback URL in Playwright and select **Run timeout checks**.
The page prints the outcome for each case. The server's `/observations`
endpoint records whether each timed-out connection closed before release.

### Read cross-origin failures

Use `VfFailure.context['statusCode']` when the browser exposes the response.
The cross-origin Chrome fixture returned `http_unauthorized` with status
`401` and `http_client_error` with status `415` in both transports. An
unreadable response had an absent status and returned
`http_connection_error` in XHR or `http_transport_error` in authenticated
Fetch. Use browser diagnostics or server logs to identify CORS when the
response is unreadable.

From the workspace root, compile the fixture and start its two loopback
origins.

```sh
vf_cors_fixture_dir="$(mktemp -d)"
dart compile js --packages=.dart_tool/package_config.json \
  -o "$vf_cors_fixture_dir/cors.js" packages/vf_dio/test/web_cors_browser.dart
node packages/vf_dio/test/support/web_cors_server.cjs "$vf_cors_fixture_dir/cors.js"
```

Open the printed `pageOrigin` in Playwright and select **Run cross-origin
checks**. The page prints all eight outcomes. The page server's
`/observations` endpoint records the API traffic, including the preflight
`PATCH` method and the actual request's JSON content type and body.

## Community replacement and optional capabilities

The default module provides the portable HTTP capability. A compliant
community provider can replace it. Keep low-level Dio options, interceptors,
multipart/replay controls and direct `.dio` access on the concrete client.

Opt in with `VfHttpModule.declare(exposeDownloadProgress: true, ...)` to
advertise `vfHttpDownloadProgressCapability`. It resolves to the same client
and only guarantees the download direction. A module with session authority
and auth policy advertises `vfHttpSessionCapability`. Declare required
capabilities at startup so a selected runtime cannot omit behavior the app
depends on. Replacement of an opted-in module must preserve all claims in its
activation unit. Use target-specific evidence before claiming upload progress.

The shared host loopback suite also verifies the
[community package:http adapter](https://github.com/v-chat-sdk/v_cli_flutter/blob/main/compatibility_tests/reference_http).
