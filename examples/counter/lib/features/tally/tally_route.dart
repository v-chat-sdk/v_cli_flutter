import 'package:material_ui/material_ui.dart';

import 'package:counter/framework/vf.dart';

import 'package:counter/features/tally/tally_controller.dart';
import 'package:counter/features/tally/tally_page.dart';

final class TallyRoute extends VfRoute<void> {
  const TallyRoute() : super(name: routeName);

  static const routeName = "tally";
  static const routePath = "/tally";
  static const controllerKey = VfKey<TallyController>(
    qualifier: "tally.controller",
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
      VfController.registration<TallyController>(
        controllerKey,
        (_) => TallyController(),
        bindingId: "tally.controller",
      ),
    ],
    builder: (context, scope, _, _, _) => VfWatch.owned(
      scope: scope,
      controllerKey: controllerKey,
      visibility: VfRouteVisibility.of(context),
      loading: (_) => const Center(child: CircularProgressIndicator()),
      error: (_, _) => const Center(child: Text('Could not load this page.')),
      builder: (_, controller) => TallyPage(controller: controller),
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
