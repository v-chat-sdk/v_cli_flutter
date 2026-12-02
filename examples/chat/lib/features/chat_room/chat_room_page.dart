import 'package:material_ui/material_ui.dart';

import '../../framework/vf.dart';
import 'chat_composer.dart';
import 'chat_message_bubble.dart';
import 'chat_room_controller.dart';

final class ChatRoomPage extends StatelessWidget {
  const ChatRoomPage({super.key, required this.controller});

  final ChatRoomController controller;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(controller.room?.title ?? 'Conversation unavailable'),
    ),
    body: SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: VfWatch(
            builder: (_) {
              final timeline = controller.timeline.value;
              if (timeline == null) {
                return Center(
                  child: Text(
                    controller.room == null
                        ? 'Choose a conversation from Team chat.'
                        : 'Start a demo from Team chat.',
                  ),
                );
              }

              return Column(
                children: [
                  Expanded(
                    child: ListView.builder(
                      reverse: true,
                      padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
                      itemCount: timeline.messages.length,
                      itemBuilder: (_, index) => ChatMessageBubble(
                        message: timeline
                            .messages[timeline.messages.length - index - 1],
                      ),
                    ),
                  ),
                  ChatComposer(onSend: controller.send),
                ],
              );
            },
          ),
        ),
      ),
    ),
  );
}
