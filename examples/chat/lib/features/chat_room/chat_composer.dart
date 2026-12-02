import 'package:material_ui/material_ui.dart';

final class ChatComposer extends StatefulWidget {
  const ChatComposer({super.key, required this.onSend});

  final bool Function(String text) onSend;

  @override
  State<ChatComposer> createState() => _ChatComposerState();
}

final class _ChatComposerState extends State<ChatComposer> {
  final _field = TextEditingController();

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  void _send() {
    if (widget.onSend(_field.text)) _field.clear();
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
    child: Row(
      children: [
        Expanded(
          child: TextField(
            controller: _field,
            decoration: const InputDecoration(
              border: OutlineInputBorder(),
              labelText: 'Message',
              counterText: '',
            ),
            maxLength: 280,
            textInputAction: TextInputAction.send,
            onSubmitted: (_) => _send(),
          ),
        ),
        const SizedBox(width: 12),
        ValueListenableBuilder(
          valueListenable: _field,
          builder: (_, value, _) => FilledButton(
            onPressed: value.text.trim().isEmpty ? null : _send,
            child: const Text('Send'),
          ),
        ),
      ],
    ),
  );
}
