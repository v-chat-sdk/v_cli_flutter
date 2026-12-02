import 'package:vf_state/vf_state.dart' show VfOwnedReactions;

import '../../framework/vf.dart';
import 'chat_message.dart';
import 'chat_room.dart';

typedef ChatTimeline = ({List<ChatMessage> messages, int unread});
typedef ChatSnapshot = ({bool signedIn, Map<ChatRoom, ChatTimeline> rooms});

/// Owns the session's local data and the stream bridge to open conversations.
final class ChatSession extends VfController {
  static const key = VfKey<ChatSession>();

  late final _snapshot = ownSignal(vfSignal(_freshSnapshot()));
  ReadonlySignal<ChatSnapshot> get snapshot => _snapshot;

  Stream<ChatTimeline?> observe(ChatRoom room) =>
      ownedSignalStream(_snapshot)
          .map((snapshot) => snapshot.rooms[room])
          .distinct();

  bool send(ChatRoom room, String text) {
    final message = text.trim();
    if (message.isEmpty || !_snapshot.peek().signedIn) return false;
    return updateIfActive(_snapshot, (snapshot) {
      final timeline = snapshot.rooms[room]!;
      return (
        signedIn: true,
        rooms: Map<ChatRoom, ChatTimeline>.unmodifiable({
          ...snapshot.rooms,
          room: (
            messages: List<ChatMessage>.unmodifiable([
              ...timeline.messages,
              (text: message, isMine: true),
            ]),
            unread: timeline.unread,
          ),
        }),
      );
    });
  }

  void markRead(ChatRoom room) {
    final snapshot = _snapshot.peek();
    final timeline = snapshot.rooms[room];
    if (timeline == null || timeline.unread == 0) return;
    writeIfActive(_snapshot, (
      signedIn: true,
      rooms: Map<ChatRoom, ChatTimeline>.unmodifiable({
        ...snapshot.rooms,
        room: (messages: timeline.messages, unread: 0),
      }),
    ));
  }

  void simulateIncoming() {
    if (!_snapshot.peek().signedIn) return;
    const incoming = <ChatRoom, List<String>>{
      ChatRoom.studio: [
        'Maya shared the revised brief.',
        'The review moved to the afternoon.',
        'Maya confirmed the launch checklist.',
      ],
      ChatRoom.fieldNotes: ['Maya dropped a note from the field.'],
    };
    updateIfActive(
      _snapshot,
      (snapshot) => (
        signedIn: true,
        rooms: Map<ChatRoom, ChatTimeline>.unmodifiable({
          for (final room in ChatRoom.values)
            room: (
              messages: List<ChatMessage>.unmodifiable([
                ...snapshot.rooms[room]!.messages,
                for (final text in incoming[room]!) (text: text, isMine: false),
              ]),
              unread: snapshot.rooms[room]!.unread + incoming[room]!.length,
            ),
        }),
      ),
    );
  }

  void signOut() => writeIfActive(_snapshot, (
    signedIn: false,
    rooms: const <ChatRoom, ChatTimeline>{},
  ));

  void start() => writeIfActive(_snapshot, _freshSnapshot());

  static ChatSnapshot _freshSnapshot() => (
    signedIn: true,
    rooms: const {
      ChatRoom.studio: (
        messages: [(text: 'Welcome to the studio.', isMine: false)],
        unread: 0,
      ),
      ChatRoom.fieldNotes: (
        messages: [(text: 'Share the next observation here.', isMine: false)],
        unread: 0,
      ),
    },
  );
}
