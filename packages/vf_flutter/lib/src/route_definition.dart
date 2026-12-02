import 'package:flutter/widgets.dart';
import 'package:vf_contracts/vf_contracts.dart';
import 'package:vf_core/vf_core.dart';

/// Prepared input and deferred wiring for one matched destination.
/// After admission, use [registrations] to open the entry scope once. Pass
/// that scope and the same entry identity to [build] on each widget build.
typedef VfPreparedRoute = ({
  VfRoute route,
  Object? url,
  Object? memory,
  Object? Function(Object value) decodeResult,
  Iterable<VfRegistration<Object>> Function() registrations,
  Widget Function(
    BuildContext context,
    VfScope scope,
    VfRouteEntry entry,
    VfCloseRouteEntry close,
  )
  build,
});

/// Presentation used for a route by the official Flutter router.
enum VfRouteTransition { platform, fade, none }

/// A portable Flutter route declaration with a location pattern and page.
/// The adapter invokes the prepared page in the exact committed entry scope.
final class VfRouteDefinition {
  const VfRouteDefinition({
    required this.path,
    required this.builder,
    this.name,
  }) : _prepare = null,
       parentName = null,
       transition = VfRouteTransition.platform;

  const VfRouteDefinition._typed({
    required this.path,
    required this.name,
    required VfPreparedRoute Function(VfRoute, bool, Type, Map<String, String>)
    this._prepare,
  }) : builder = _requireTypedAdapter,
       parentName = null,
       transition = VfRouteTransition.platform;

  const VfRouteDefinition._presented({
    required this.path,
    required this.name,
    required this.builder,
    required this._prepare,
    required this.parentName,
    required this.transition,
  });

  /// The exact route name of the parent, if this is a nested presentation.
  final String? parentName;

  /// The page transition, defaulting to the platform presentation.
  final VfRouteTransition transition;

  /// Copies this definition with presentation metadata, retaining its route
  /// pattern, builder, and typed preparation contract.
  VfRouteDefinition withPresentation({
    String? parentName,
    VfRouteTransition transition = VfRouteTransition.platform,
  }) => VfRouteDefinition._presented(
    path: path,
    name: name,
    builder: builder,
    prepare: _prepare,
    parentName: parentName,
    transition: transition,
  );

  final String path;
  final String? name;
  final Widget Function(BuildContext context, VfRoute route) builder;
  final VfPreparedRoute Function(VfRoute, bool, Type, Map<String, String>)?
  _prepare;

  /// Defines the codecs and wiring generated for one destination. The typed
  /// callbacks are captured here so a heterogeneous registry stays checked.
  static VfRouteDefinition typed<U, M, R>({
    required String path,
    required String name,
    required VfRouteUrlCodec<U> urlCodec,
    required VfRouteMemoryCodec<M> memoryCodec,
    required VfRouteResultCodec<R> decodeResult,
    Iterable<VfRegistration<Object>> Function(U url, M memory)? registrations,
    required Widget Function(
      BuildContext context,
      VfScope scope,
      U url,
      M memory,
      VfRouteHandle<R> route,
    )
    builder,
  }) => VfRouteDefinition._typed(
    path: path,
    name: name,
    prepare: (request, fromUrl, resultType, matchedPathParameters) {
      if ((request.resultType != dynamic && request.resultType != R) ||
          (resultType != dynamic && resultType != R)) {
        throw const VfFailure(
          code: 'invalid_route_result',
          operation: 'prepare_route',
          message: 'Use the result type declared by this destination.',
        );
      }

      final (url, canonicalUri) = _validate(
        () {
          final uri = _appUri(request.uri);
          if ((request.name != null && request.name != name) ||
              !_matchesParameters(
                request.pathParameters,
                matchedPathParameters,
              ) ||
              !_matchesParameters(
                request.queryParameters,
                uri.queryParameters,
              )) {
            throw const FormatException(
              'Expected the matched name and parameters.',
            );
          }
          final decoded = urlCodec.decode(uri);
          final canonical = _appUri(urlCodec.encode(decoded));
          if (canonical.path != uri.path) {
            throw const FormatException(
              'The encoder changed the matched path.',
            );
          }
          return (decoded, canonical);
        },
        code: 'invalid_route_url',
        message: 'Provide the declared URL parameters for the matched route.',
      );
      final (memory, payload) = _validate(
        () {
          if (!fromUrl) {
            final decoded = memoryCodec.decode(request.arguments);
            return (decoded, memoryCodec.encode(decoded));
          }
          final fallback = memoryCodec.fromUrl;
          if (fallback != null) return (fallback(), null);
          throw const FormatException('This route requires in-process input.');
        },
        code: 'invalid_route_memory',
        message: 'Open the destination with its declared in-process arguments.',
      );

      return (
        route: VfRoute<R>(
          name: name,
          uri: canonicalUri,
          pathParameters: Map.unmodifiable(matchedPathParameters),
          queryParameters: canonicalUri.queryParameters,
          arguments: payload,
        ),
        url: url,
        memory: memory,
        decodeResult: decodeResult,
        registrations: () => registrations?.call(url, memory) ?? const [],
        build: (context, scope, entry, close) => builder(
          context,
          scope,
          url,
          memory,
          (entry: entry, close: ([R? result]) => close(entry.id, result)),
        ),
      );
    },
  );

  /// Call after matching a name or URL and before starting guards, binding an
  /// entry scope or invoking a page builder. External links and restored URL
  /// entries use [fromUrl] and apply the declared memory fallback. Supply
  /// [resultType] for a push with an explicitly requested result type.
  /// The adapter provides [matchedPathParameters] from matching the request
  /// URI. Any legacy scalar parameters supplied by the caller must agree.
  /// The URL codec can canonicalize the query while preserving the matched
  /// path and its segment boundaries.
  VfPreparedRoute prepare(
    VfRoute request, {
    bool fromUrl = false,
    Type resultType = dynamic,
    Map<String, String> matchedPathParameters = const {},
  }) {
    final prepare = _prepare;
    if (prepare != null) {
      return prepare(request, fromUrl, resultType, matchedPathParameters);
    }
    final route = fromUrl
        ? VfRoute(
            name: request.name,
            uri: request.uri,
            pathParameters: request.pathParameters,
            queryParameters: request.queryParameters,
          ).snapshot()
        : request.snapshot();
    return (
      route: route,
      url: route.uri,
      memory: route.arguments,
      decodeResult: (value) => value,
      registrations: () => const [],
      build: (context, _, _, _) => builder(context, route),
    );
  }

  static bool _matchesParameters(
    Map<String, String> supplied,
    Map<String, String> matched,
  ) => supplied.entries.every((entry) => matched[entry.key] == entry.value);

  static Uri _appUri(Uri? uri) {
    if (uri == null ||
        uri.hasScheme ||
        uri.hasAuthority ||
        !uri.path.startsWith('/')) {
      throw const FormatException('Expected an absolute path within the app.');
    }
    return uri;
  }

  static T _validate<T>(
    T Function() decode, {
    required String code,
    required String message,
  }) {
    try {
      return decode();
    } on Object {
      throw VfFailure(code: code, operation: 'prepare_route', message: message);
    }
  }

  static Widget _requireTypedAdapter(BuildContext context, VfRoute route) {
    throw const VfFailure(
      code: 'typed_route_adapter_required',
      operation: 'build_route',
      message:
          'Prepare and build this destination through a typed route adapter.',
    );
  }
}
