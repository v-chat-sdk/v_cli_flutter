enum ChatRoom {
  studio('studio', 'Studio'),
  fieldNotes('field', 'Field notes');

  const ChatRoom(this.id, this.title);

  final String id;
  final String title;

  static ChatRoom? fromId(String id) {
    for (final room in values) {
      if (room.id == id) return room;
    }
    return null;
  }
}
