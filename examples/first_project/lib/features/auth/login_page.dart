import 'package:material_ui/material_ui.dart';

import 'demo_access_form.dart';
import 'login_controller.dart';

final class LoginPage extends StatelessWidget {
  const LoginPage({super.key, required this.controller});

  final LoginController controller;

  @override
  Widget build(BuildContext context) => DemoAccessForm(
    controller: controller,
    title: 'Your demo profile',
    subtitle: 'Enter your demo details to open your workspace.',
    submitLabel: 'Open workspace',
    alternateLabel: 'Create a demo profile',
    alternatePath: '/register',
  );
}
