import 'dart:async';
import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:vf_mcp/vf_mcp.dart';

import '../command_context.dart';
import '../command_result.dart';
import '../inspection/inspection_exception.dart';
import '../inspection/session_protocol.dart';
import '../inspection/session_reader.dart';
import '../inspection/session_selector.dart';
import '../inspection/session_store.dart';

part 'mcp_serve_command.dart';

/// Starts a local VF inspection server through an explicit subcommand.
final class McpCommand extends Command<CommandResult> {
  McpCommand(CommandContext context) {
    addSubcommand(_McpServeCommand(context));
  }

  @override
  String get name => 'mcp';

  @override
  String get description =>
      'Serve authorized development diagnostics over STDIO.';
}
