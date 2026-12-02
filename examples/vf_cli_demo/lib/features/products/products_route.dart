import 'package:material_ui/material_ui.dart';

import 'package:vf_cli_demo/framework/vf.dart';

import 'package:vf_cli_demo/features/products/products_controller.dart';
import 'package:vf_cli_demo/features/products/products_page.dart';

final class ProductsRoute extends VfRoute<void> {
  const ProductsRoute() : super(name: routeName);

  static const routeName = "products";
  static const routePath = "/products";
  static const controllerKey = VfKey<ProductsController>(
    qualifier: "products.controller",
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
      VfController.registration<ProductsController>(
        controllerKey,
        (_) => ProductsController(),
        bindingId: "products.controller",
      ),
    ],
    builder: (context, scope, _, _, _) => VfWatch.owned(
      scope: scope,
      controllerKey: controllerKey,
      visibility: VfRouteVisibility.of(context),
      loading: (_) => const Center(child: CircularProgressIndicator()),
      error: (_, _) => const Center(child: Text('Could not load this page.')),
      builder: (_, controller) => ProductsPage(controller: controller),
    ),
  );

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
