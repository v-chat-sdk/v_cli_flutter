import 'package:material_ui/material_ui.dart';

import '../../framework/vf.dart';
import '../chat_room/chat_room_route.dart';
import 'chat_home_page.dart';
import 'chat_session.dart';

/// The shell keeps the chat fixture while its child conversations come and go.
final chatHomeRoute = VfRouteDefinition.typed<Null, Null, void>(
  path: '/',
  name: 'home',
  urlCodec: (encode: (_) => Uri(path: '/'), decode: (_) => null),
  memoryCodec: (encode: (_) => null, decode: (_) => null, fromUrl: () => null),
  decodeResult: (_) => throw const FormatException('Expected no result.'),
  registrations: (_, _) => [
    VfController.registration<ChatSession>(
      ChatSession.key,
      (_) => ChatSession(),
      bindingId: 'chat.session',
    ),
  ],
  builder: (context, scope, _, _, _) => VfWatch.owned(
    scope: scope,
    controllerKey: ChatSession.key,
    visibility: VfRouteVisibility.of(context),
    loading: (_) =>
        const Scaffold(body: Center(child: CircularProgressIndicator())),
    error: (_, _) =>
        const Scaffold(body: Center(child: Text('Could not start Team chat.'))),
    builder: (_, session) => ChatHomePage(
      session: session,
      onOpenRoom: (room) async {
        final router = await scope.findAsync(VfRouterModule.routerKey);
        if (!scope.isOpen) return;
        await router.push<void>(ChatRoomRoute(id: room.id));
      },
    ),
  ),
);
