import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'package:first_project/framework/vf.dart';
import 'package:first_project/models/demo_profile.dart';

import 'demo_access_controller.dart';

final class DemoAccessForm extends StatefulWidget {
  const DemoAccessForm({
    super.key,
    required this.controller,
    required this.title,
    required this.subtitle,
    required this.submitLabel,
    required this.alternateLabel,
    required this.alternatePath,
  });

  final DemoAccessController controller;
  final String title;
  final String subtitle;
  final String submitLabel;
  final String alternateLabel;
  final String alternatePath;

  @override
  State<DemoAccessForm> createState() => _DemoAccessFormState();
}

final class _DemoAccessFormState extends State<DemoAccessForm> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _name;
  late final TextEditingController _email;
  late final TextEditingController _city;

  @override
  void initState() {
    super.initState();
    final saved = widget.controller.savedProfile;
    _name = TextEditingController(text: saved?.name);
    _email = TextEditingController(text: saved?.email);
    _city = TextEditingController(text: saved?.city);
  }

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    _city.dispose();
    super.dispose();
  }

  void _submit() {
    if (!_formKey.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    unawaited(
      widget.controller.submit(
        DemoProfile(
          name: _name.text.trim(),
          email: _email.text.trim(),
          city: _city.text.trim(),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 28),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 448),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: colors.surface,
                  border: Border.all(color: colors.outlineVariant),
                  borderRadius: BorderRadius.circular(28),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(28),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Icon(
                          Icons.dashboard_rounded,
                          size: 30,
                          color: colors.primary,
                        ),
                      ),
                      const SizedBox(height: 18),
                      Text('First Project', style: theme.textTheme.labelLarge),
                      const SizedBox(height: 8),
                      Text(widget.title, style: theme.textTheme.headlineMedium),
                      const SizedBox(height: 8),
                      Text(widget.subtitle, style: theme.textTheme.bodyLarge),
                      const SizedBox(height: 24),
                      VfWatch(
                        builder: (_) {
                          final busy = widget.controller.busy.value;
                          final error = widget.controller.error.value;
                          return Form(
                            key: _formKey,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                TextFormField(
                                  controller: _name,
                                  enabled: !busy,
                                  textInputAction: TextInputAction.next,
                                  textCapitalization: TextCapitalization.words,
                                  decoration: const InputDecoration(
                                    labelText: 'Full name',
                                    prefixIcon: Icon(Icons.badge_outlined),
                                  ),
                                  validator: (value) =>
                                      _required(value, 'Enter your name.'),
                                ),
                                const SizedBox(height: 12),
                                TextFormField(
                                  controller: _email,
                                  enabled: !busy,
                                  keyboardType: TextInputType.emailAddress,
                                  textInputAction: TextInputAction.next,
                                  decoration: const InputDecoration(
                                    labelText: 'Email address',
                                    prefixIcon: Icon(Icons.mail_outline),
                                  ),
                                  validator: _validateEmail,
                                ),
                                const SizedBox(height: 12),
                                TextFormField(
                                  controller: _city,
                                  enabled: !busy,
                                  textInputAction: TextInputAction.done,
                                  textCapitalization: TextCapitalization.words,
                                  decoration: const InputDecoration(
                                    labelText: 'City',
                                    prefixIcon: Icon(
                                      Icons.location_on_outlined,
                                    ),
                                  ),
                                  validator: (value) =>
                                      _required(value, 'Enter your city.'),
                                  onFieldSubmitted: (_) => _submit(),
                                ),
                                if (error != null) ...[
                                  const SizedBox(height: 12),
                                  Semantics(
                                    liveRegion: true,
                                    child: Text(
                                      error,
                                      style: TextStyle(color: colors.error),
                                    ),
                                  ),
                                ],
                                const SizedBox(height: 20),
                                Semantics(
                                  container: busy,
                                  liveRegion: busy,
                                  label: busy ? 'Saving profile' : null,
                                  child: FilledButton(
                                    onPressed: busy ? null : _submit,
                                    style: FilledButton.styleFrom(
                                      minimumSize: const Size(0, 48),
                                    ),
                                    child: busy
                                        ? const Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              SizedBox.square(
                                                dimension: 16,
                                                child:
                                                    CircularProgressIndicator(
                                                      strokeWidth: 2,
                                                    ),
                                              ),
                                              SizedBox(width: 10),
                                              Text('Saving profile…'),
                                            ],
                                          )
                                        : Text(widget.submitLabel),
                                  ),
                                ),
                                const SizedBox(height: 8),
                                TextButton(
                                  onPressed: busy
                                      ? null
                                      : () => widget.controller.openAlternate(
                                          widget.alternatePath,
                                        ),
                                  child: Text(widget.alternateLabel),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Use sample details. This demo saves them on this device.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                        textAlign: TextAlign.center,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

String? _required(String? value, String message) =>
    value == null || value.trim().isEmpty ? message : null;

String? _validateEmail(String? value) {
  if (value == null ||
      !RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(value.trim())) {
    return 'Enter a valid email address.';
  }
  return null;
}
