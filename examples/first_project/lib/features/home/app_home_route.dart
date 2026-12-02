import 'package:material_ui/material_ui.dart';

import 'package:first_project/framework/vf.dart';

import 'app_home_controller.dart';
import 'app_home_page.dart';

/// The typed destination for [AppHomePage].
final class AppHomeRoute extends VfRoute<void> {
  const AppHomeRoute() : super(name: routeName);

  static const routeName = 'app_home';
  static const routePath = '/home';
  static const controllerKey = VfKey<AppHomeController>(
    qualifier: 'app_home.controller',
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
      VfController.registration<AppHomeController>(
        controllerKey,
        (_) => AppHomeController(),
        bindingId: 'app_home.controller',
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
      builder: (_, controller) => AppHomePage(controller: controller),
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
