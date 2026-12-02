import 'package:vf_router/vf_router.dart' show VfRouteDefinition;

import '../features/chat_room/chat_room_route.dart' as route0;

List<VfRouteDefinition> vfGeneratedRoutes() => [
  // vf-route-v1 {"sourcePath":"lib/features/chat_room/chat_room_route.dart","symbol":"ChatRoomRoute","id":"chat_room","path":"/rooms/:id","codec":"segments","feature":"chat_room","bindingKey":"chat_room.controller","declarationSha256":"3ce609f947d57526102ded43358f660913aacd7eacd3d246661953218767b025"}
  // vf-route-v2 {"id":"chat_room","details":{"attachedPage":false,"bindingKey":"chat_room.controller","generatedTests":{"contentVersion":1,"paths":["test/features/chat_room/chat_room_controller_test.dart","test/features/chat_room/chat_room_page_test.dart"]},"name":"chat_room","page":{"path":"lib/features/chat_room/chat_room_page.dart","symbol":"ChatRoomPage"},"parameters":[{"location":"path","name":"id","nullable":false,"scalar":"string"}],"parent":"home","source":{"path":"lib/features/chat_room/chat_room_route.dart","symbol":"ChatRoomRoute"}}}
  route0.ChatRoomRoute.definition.withPresentation(parentName: 'home'),
];
