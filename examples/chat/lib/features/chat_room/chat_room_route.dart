import 'package:material_ui/material_ui.dart';

import 'package:chat/framework/vf.dart';

import 'package:chat/features/chat_room/chat_room_controller.dart';
import 'package:chat/features/chat_room/chat_room_page.dart';

typedef _RouteUrl = ({String id});

final class ChatRoomRoute extends VfRoute<void> {
  const ChatRoomRoute({required String id})
    : _url = (id: id),
      super(name: routeName);

  static const routeName = "chat_room";
  static const routePath = "/rooms/:id";
  static const controllerKey = VfKey<ChatRoomController>(
    qualifier: "chat_room.controller",
  );

  final _RouteUrl _url;

  @override
  Uri get uri => _encode(_url);

  static final definition = VfRouteDefinition.typed<_RouteUrl, Null, void>(
    path: routePath,
    name: routeName,
    urlCodec: (encode: _encode, decode: _decode),
    memoryCodec: (
      encode: (_) => null,
      decode: _decodeMemory,
      fromUrl: () => null,
    ),
    decodeResult: (_) => throw const FormatException('Expected no result.'),
    registrations: (url, _) => [
      VfController.registration<ChatRoomController>(
        controllerKey,
        (_) => ChatRoomController(id: url.id),
        bindingId: "chat_room.controller",
      ),
    ],
    builder: (context, scope, _, _, _) => VfWatch.owned(
      scope: scope,
      controllerKey: controllerKey,
      visibility: VfRouteVisibility.of(context),
      loading: (_) => const Center(child: CircularProgressIndicator()),
      error: (_, _) => const Center(child: Text('Could not load this page.')),
      builder: (_, controller) => ChatRoomPage(controller: controller),
    ),
  );

  static Uri _encode(_RouteUrl url) =>
      Uri(pathSegments: ['', "rooms", _pathValue(url.id.toString())]);

  static _RouteUrl _decode(Uri uri) {
    final segments = uri.pathSegments;
    if (uri.hasFragment ||
        segments.length != 2 ||
        segments[0] != "rooms" ||
        uri.hasQuery) {
      throw const FormatException(
        'Expected the declared route path and query.',
      );
    }
    return (id: _pathValue(segments[1]));
  }

  static String _pathValue(String value) {
    if (value.isEmpty || value == '.' || value == '..') {
      throw const FormatException('Expected a nonempty route parameter.');
    }
    return value;
  }

  static Null _decodeMemory(Object? value) {
    if (value != null) {
      throw const FormatException('Expected no route argument.');
    }
    return null;
  }
}
