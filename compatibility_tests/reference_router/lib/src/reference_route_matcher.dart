import 'package:vf_flutter/navigation_adapter.dart';
import 'package:vf_flutter/vf_flutter.dart';

/// Matches [VfRoute] requests against declared [VfRouteDefinition] patterns.
final class ReferenceRouteMatcher {
  ReferenceRouteMatcher(Iterable<VfRouteDefinition> definitions)
    : _definitions = List<VfRouteDefinition>.unmodifiable(definitions);

  final List<VfRouteDefinition> _definitions;

  ({VfRouteDefinition definition, VfRoute route}) resolve(VfRoute request) {
    final suppliedUri = request.uri;
    if (suppliedUri != null) {
      if (suppliedUri.hasScheme ||
          suppliedUri.hasAuthority ||
          !suppliedUri.path.startsWith('/')) {
        throw _invalidRoute;
      }
      for (final definition in _definitions) {
        final params = _matchPath(definition.path, suppliedUri.path);
        if (params == null) continue;
        final query = Map<String, String>.unmodifiable(
          suppliedUri.queryParameters,
        );
        if ((request.name != null && request.name != definition.name) ||
            (request.pathParameters.isNotEmpty &&
                !_mapsEqual(request.pathParameters, params)) ||
            (request.queryParameters.isNotEmpty &&
                !_mapsEqual(request.queryParameters, query))) {
          throw _invalidRoute;
        }
        return (
          definition: definition,
          route: VfRoute(
            name: definition.name,
            uri: Uri(
              path: suppliedUri.path,
              queryParameters: query.isEmpty ? null : query,
            ),
            pathParameters: params,
            queryParameters: query,
            arguments: request.arguments,
          ),
        );
      }
      throw _invalidRoute;
    }

    final name = request.name;
    if (name == null || name.isEmpty) throw _invalidRoute;
    for (final definition in _definitions) {
      if (definition.name != name) continue;
      final builtPath = _buildPath(definition.path, request.pathParameters);
      if (builtPath == null) throw _invalidRoute;
      final query = Map<String, String>.unmodifiable(request.queryParameters);
      final params = Map<String, String>.unmodifiable(request.pathParameters);
      return (
        definition: definition,
        route: VfRoute(
          name: definition.name,
          uri: Uri(
            path: builtPath,
            queryParameters: query.isEmpty ? null : query,
          ),
          pathParameters: params,
          queryParameters: query,
          arguments: request.arguments,
        ),
      );
    }
    throw _invalidRoute;
  }

  static Map<String, String>? _matchPath(String pattern, String actualPath) {
    final patternSegments = _segments(pattern);
    final actualSegments = _segments(actualPath);
    if (patternSegments.length != actualSegments.length) return null;
    final params = <String, String>{};
    for (var i = 0; i < patternSegments.length; i++) {
      final expected = patternSegments[i];
      final actual = actualSegments[i];
      if (expected.startsWith(':') && expected.length > 1) {
        params[expected.substring(1)] = Uri.decodeComponent(actual);
      } else if (expected != actual) {
        return null;
      }
    }
    return Map<String, String>.unmodifiable(params);
  }

  static String? _buildPath(String pattern, Map<String, String> params) {
    final segments = _segments(pattern);
    if (segments.isEmpty) return '/';
    final built = <String>[];
    final used = <String>{};
    for (final segment in segments) {
      if (segment.startsWith(':') && segment.length > 1) {
        final key = segment.substring(1);
        final value = params[key];
        if (value == null || value.isEmpty) return null;
        used.add(key);
        built.add(Uri.encodeComponent(value));
      } else {
        built.add(segment);
      }
    }
    if (used.length != params.length) return null;
    return '/${built.join('/')}';
  }

  static List<String> _segments(String path) =>
      path.split('/').where((segment) => segment.isNotEmpty).toList();

  static bool _mapsEqual(Map<String, String> left, Map<String, String> right) {
    if (left.length != right.length) return false;
    for (final entry in left.entries) {
      if (right[entry.key] != entry.value) return false;
    }
    return true;
  }

  static const _invalidRoute = VfFailure(
    code: 'invalid_route',
    operation: 'navigate',
    message: 'Provide a declared name with its path parameters or a matching absolute app URI.',
  );
}
