part of 'vf_router.dart';

/// A route request or resolved location without Flutter widget types.
///
/// Typed destinations carry their push result as [R]. The URI contains
/// addressable inputs. [arguments] belongs to the in-process request only.
base class VfRoute<R> {
  const VfRoute({
    this.name,
    this.uri,
    this.pathParameters = const {},
    this.queryParameters = const {},
    this.arguments,
  });

  final String? name;
  final Uri? uri;
  final Map<String, String> pathParameters;
  final Map<String, String> queryParameters;
  final Object? arguments;

  /// Preserves repeated URL values. The scalar legacy map is a fallback for
  /// name-only requests that have not been resolved to a URI.
  Map<String, List<String>> get queryParametersAll =>
      uri?.queryParametersAll ??
      Map.unmodifiable(
        queryParameters.map(
          (key, value) => MapEntry(key, List.unmodifiable([value])),
        ),
      );

  Type get resultType => R;

  Future<R?> _pushWith(Future<T?> Function<T>(VfRoute to) push) =>
      push<R>(this);

  /// Captures the resolved location for asynchronous admission. A memory
  /// codec must provide a stable value when the argument needs a snapshot.
  VfRoute<R> snapshot() => VfRoute<R>(
    name: name,
    uri: uri,
    pathParameters: Map.unmodifiable(pathParameters),
    queryParameters: Map.unmodifiable(queryParameters),
    arguments: arguments,
  );
}

/// Uses a typed value to encode an app URI and decode an incoming app URI.
/// Read segments and repeated query values from the URI's decoded views.
/// Encode Unicode and reserved characters through the `Uri` constructor.
typedef VfRouteUrlCodec<U> = ({
  Uri Function(U value) encode,
  U Function(Uri uri) decode,
});

/// Converts typed process-local input to/from a request payload. Use
/// `fromUrl` to provide a fallback for a direct link or restored URL. A null
/// fallback callback makes such entry invalid. Codecs snapshot mutable
/// inputs so guards and the page receive stable values across awaits.
typedef VfRouteMemoryCodec<M> = ({
  Object? Function(M value) encode,
  M Function(Object? payload) decode,
  M Function()? fromUrl,
});

/// Checks a non-null native or typed page-close value. Throw on an invalid
/// value. Encode a resultless close as its own navigation reason.
typedef VfRouteResultCodec<R> = R Function(Object value);
