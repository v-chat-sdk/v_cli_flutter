import 'package:material_ui/material_ui.dart';

import 'package:first_project/framework/vf.dart';

import 'register_controller.dart';
import 'register_page.dart';

/// The typed destination for [RegisterPage].
final class RegisterRoute extends VfRoute<void> {
  const RegisterRoute() : super(name: routeName);

  static const routeName = 'register';
  static const routePath = '/register';
  static const controllerKey = VfKey<RegisterController>(
    qualifier: 'register.controller',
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
      VfController.registration<RegisterController>(
        controllerKey,
        (_) => RegisterController(),
        bindingId: 'register.controller',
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
      builder: (_, controller) => RegisterPage(controller: controller),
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
