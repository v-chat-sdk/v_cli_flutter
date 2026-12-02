import 'package:material_ui/material_ui.dart';

import 'package:light_app/framework/vf.dart';

import 'review_controller.dart';
import 'review_page.dart';

/// The typed destination for [ReviewPage].
final class ReviewRoute extends VfRoute<void> {
  const ReviewRoute() : super(name: routeName);

  static const routeName = 'review';
  static const routePath = '/review';
  static const controllerKey = VfKey<ReviewController>(
    qualifier: 'review.controller',
  );

  @override
  Uri get uri => _encode(null);

  static final definition = VfRouteDefinition.typed<Null, Null, void>(
    path: routePath,
    name: routeName,
    urlCodec: (encode: _encode, decode: _decode),
    memoryCodec: (
      encode: (_) => null,
      decode: _decodeMemory,
      fromUrl: () => null,
    ),
    decodeResult: (_) => throw const FormatException('Expected no result.'),
    registrations: (_, _) => [
      VfController.registration<ReviewController>(
        controllerKey,
        (_) => ReviewController(),
        bindingId: 'review.controller',
      ),
    ],
    builder: (context, scope, _, _, _) => _buildPage(context, scope),
  );

  static Widget _buildPage(BuildContext context, VfScope scope) {
    return VfWatch.owned(
      scope: scope,
      controllerKey: controllerKey,
      visibility: VfRouteVisibility.of(context),
      loading: (_) => const Center(child: CircularProgressIndicator()),
      error: (_, _) => const Center(child: Text('Could not load this page.')),
      builder: (_, controller) => ReviewPage(controller: controller),
    );
  }

  static Uri _encode(Null _) => Uri(path: routePath);

  static Null _decode(Uri uri) {
    if (uri.path != routePath || uri.hasQuery || uri.hasFragment) {
      throw const FormatException('Expected the declared route path.');
    }
    return null;
  }

  static Null _decodeMemory(Object? value) {
    if (value != null) {
      throw const FormatException('Expected no route argument.');
    }
    return null;
  }
}
