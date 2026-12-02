import 'package:material_ui/material_ui.dart';

import '../../framework/vf.dart';
import 'chat_room.dart';
import 'chat_session.dart';

final class ChatHomePage extends StatelessWidget {
  const ChatHomePage({
    required this.session,
    required this.onOpenRoom,
    super.key,
  });

  final ChatSession session;
  final Future<void> Function(ChatRoom) onOpenRoom;

  @override
  Widget build(BuildContext context) {
    return VfWatch(
      builder: (_) {
        final snapshot = session.snapshot.value;
        return Scaffold(
          appBar: AppBar(
            leading: const Icon(Icons.forum_outlined),
            title: const Text('Team chat'),
            actions: [
              if (snapshot.signedIn)
                IconButton(
                  tooltip: 'Sign out',
                  onPressed: session.signOut,
                  icon: const Icon(Icons.logout),
                ),
              const SizedBox(width: 12),
            ],
          ),
          body: snapshot.signedIn
              ? _conversations(context, snapshot)
              : Center(
                  child: FilledButton(
                    onPressed: session.start,
                    child: const Text('Start demo'),
                  ),
                ),
        );
      },
    );
  }

  Widget _conversations(BuildContext context, ChatSnapshot snapshot) {
    final theme = Theme.of(context);

    return SafeArea(
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 28, 20, 24),
            children: [
              Text('Conversations', style: theme.textTheme.headlineSmall),
              const SizedBox(height: 8),
              Text(
                'Practice with local messages from Maya.',
                style: theme.textTheme.bodyMedium,
              ),
              const SizedBox(height: 20),
              for (final room in ChatRoom.values)
                Card(
                  clipBehavior: Clip.antiAlias,
                  child: ListTile(
                    leading: CircleAvatar(
                      child: Icon(switch (room) {
                        ChatRoom.studio => Icons.design_services_outlined,
                        ChatRoom.fieldNotes => Icons.edit_location_alt_outlined,
                      }),
                    ),
                    title: Text(room.title),
                    subtitle: Text(
                      snapshot.rooms[room]!.messages.last.text,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: snapshot.rooms[room]!.unread > 0
                        ? Chip(
                            label: Text(
                              '${snapshot.rooms[room]!.unread} unread',
                            ),
                          )
                        : const Icon(Icons.chevron_right),
                    onTap: () => onOpenRoom(room),
                  ),
                ),
              const SizedBox(height: 20),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: OutlinedButton.icon(
                  onPressed: session.simulateIncoming,
                  icon: const Icon(Icons.bolt),
                  label: const Text('Simulate incoming messages'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
