import 'package:vf_state/vf_state.dart' show VfOwnedReactions;

import '../../framework/vf.dart';
import '../chat/chat_room.dart';
import '../chat/chat_session.dart';

/// Owns the selected room's live projection for this navigation entry.
final class ChatRoomController extends VfController {
  ChatRoomController({required String id}) : room = ChatRoom.fromId(id);

  final ChatRoom? room;
  late final ChatSession _session;

  late final _timeline = ownSignal(vfSignal<ChatTimeline?>(null));
  ReadonlySignal<ChatTimeline?> get timeline => _timeline;

  @override
  Future<void> onInit() async {
    final selected = room;
    if (selected == null) return;

    _session = await scope!.findAsync(ChatSession.key);
    if (!isActive) return;
    writeIfActive(_timeline, _session.snapshot.peek().rooms[selected]);
    await ownedSubscription<ChatTimeline?>(
      (timeline) => writeIfActive(_timeline, timeline),
    ).replace(_session.observe(selected));
  }

  @override
  void onReady() {
    if (room case final selected?) _session.markRead(selected);
  }

  bool send(String text) {
    final selected = room;
    if (selected == null || !isActive || _timeline.peek() == null) return false;
    return _session.send(selected, text);
  }
}
