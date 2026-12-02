import 'package:material_ui/material_ui.dart';

import 'package:first_project/framework/vf.dart';

import 'splash_controller.dart';
import 'splash_page.dart';

/// The typed destination for [SplashPage].
final class SplashRoute extends VfRoute<void> {
  const SplashRoute() : super(name: routeName);

  static const routeName = 'splash';
  static const routePath = '/splash';
  static const controllerKey = VfKey<SplashController>(
    qualifier: 'splash.controller',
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
      VfController.registration<SplashController>(
        controllerKey,
        (_) => SplashController(),
        bindingId: 'splash.controller',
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
      builder: (_, controller) => SplashPage(controller: controller),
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
