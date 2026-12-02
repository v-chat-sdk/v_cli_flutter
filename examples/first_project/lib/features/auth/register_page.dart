import 'package:material_ui/material_ui.dart';

import 'demo_access_form.dart';
import 'register_controller.dart';

final class RegisterPage extends StatelessWidget {
  const RegisterPage({super.key, required this.controller});

  final RegisterController controller;

  @override
  Widget build(BuildContext context) => DemoAccessForm(
    controller: controller,
    title: 'Create your profile',
    subtitle: 'Choose the details you want to see in your workspace.',
    submitLabel: 'Create profile',
    alternateLabel: 'Back to login',
    alternatePath: '/login',
  );
}
