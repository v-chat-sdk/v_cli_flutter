part of 'mcp_command.dart';

final class _McpServeCommand extends Command<CommandResult> {
  _McpServeCommand(this._context) {
    argParser
      ..addOption('project', help: 'Generated VF project directory.')
      ..addOption('env', help: 'Select the exact environment name.')
      ..addOption('instance', help: 'Select the exact running instance ID.')
      ..addOption('session', help: 'Select the exact diagnostic session ID.')
      ..addFlag(
        'discover',
        negatable: false,
        help: 'Allow explicit discovery of authorized local sessions.',
      );
  }

  final CommandContext _context;

  @override
  String get name => 'serve';

  @override
  String get description => 'Serve read-only VF diagnostics over STDIO.';

  @override
  Future<CommandResult> run() async {
    final arguments = argResults!;
    final sessionId = arguments.option('session');
    final discover = arguments.flag('discover');
    if (arguments.rest.isNotEmpty ||
        (discover && sessionId != null) ||
        [
          'project',
          'env',
          'instance',
          'session',
        ].any((name) => arguments.option(name)?.trim().isEmpty ?? false) ||
        (sessionId != null && !isValidVfMcpSessionId(sessionId))) {
      return const CommandResult.usageError(
        'Use vf mcp serve with named options; --session and --discover are exclusive.',
      );
    }
    final project = arguments.option('project') ?? _context.workingDirectory;
    try {
      final canonical = await Directory(project).resolveSymbolicLinks();
      final projectId = await loadProjectAppId(canonical);
      final store = SessionStore(projectRoot: canonical);
      final reader = SessionReader(store: store);
      const role = SessionClientRole.mcp;
      const shortlistLimit = 32;
      const discoveryBudget = vfMcpDefaultToolTimeout;
      var closing = false;
      final selection = SessionFilter(
        appId: projectId,
        environment: arguments.option('env'),
        instanceId: arguments.option('instance'),
      );

      // One verifier at a time across all callbacks. The slot remains owned
      // until the underlying handshake settles, even if a caller times out.
      var verificationTail = Future<void>.value();
      Future<VfMcpSessionBinding> verify(
        String candidateSession,
        String environment,
        String instanceId,
        Object expectedIdentity, {
        Stopwatch? elapsed,
      }) async {
        final previous = verificationTail;
        final finished = Completer<void>();
        verificationTail = finished.future;
        await previous;
        try {
          if (closing ||
              (elapsed != null && elapsed.elapsed >= discoveryBudget)) {
            throw const InspectionException(
              InspectionErrorCode.captureUnavailable,
              'Session discovery has stopped.',
            );
          }
          final filter = SessionFilter(
            appId: projectId,
            environment: environment,
            instanceId: instanceId,
            sessionId: candidateSession,
          );
          final summary = await reader.verifySession(
            filter: filter,
            client: role,
          );
          final identity = summary.identity;
          if (summary.projectRoot != canonical ||
              identity != expectedIdentity ||
              identity.appId != projectId ||
              !identity.isRoleAware ||
              !identity.hasSafeIdentifiers ||
              !isValidVfMcpSessionId(identity.sessionId) ||
              identity.role?.name == 'production' ||
              identity.buildMode?.name != 'debug') {
            throw const InspectionException(
              InspectionErrorCode.authorizationDenied,
              'The selected session identity could not be authorized.',
            );
          }
          return (
            projectId: projectId,
            identity: identity,
            reader: reader.asRoleAwareDiagnosticReader(
              filter: filter,
              client: role,
            ),
          );
        } finally {
          finished.complete();
        }
      }

      // Refuse overlapping discovery work before scanning, and retain the
      // admission until the operation settles after any caller timeout.
      var discoveryBusy = false;
      Future<T> admit<T>(Future<T> Function() operation) async {
        if (discoveryBusy) {
          throw const InspectionException(
            InspectionErrorCode.captureUnavailable,
            'Session discovery is busy.',
          );
        }
        discoveryBusy = true;
        try {
          return await operation();
        } finally {
          discoveryBusy = false;
        }
      }

      Future<VfMcpSessionBinding> resolve(
        String requestedSession, {
        Stopwatch? budget,
      }) => admit(() async {
        final elapsed = budget ?? (Stopwatch()..start());
        if (closing) {
          throw const InspectionException(
            InspectionErrorCode.captureUnavailable,
            'Session discovery has stopped.',
          );
        }
        if (!isValidVfMcpSessionId(requestedSession)) {
          throw const InspectionException(
            InspectionErrorCode.invalidArguments,
            'The requested session identifier is invalid.',
          );
        }
        final scan = await store.scan();
        final matches = scan.active
            .where(selection.matches)
            .where(
              (descriptor) => descriptor.identity.sessionId == requestedSession,
            )
            .take(2)
            .toList();
        if (scan.rejectedCount != 0 || matches.length != 1) {
          throw const InspectionException(
            InspectionErrorCode.sessionNotFound,
            'The requested session could not be selected unambiguously.',
          );
        }
        final identity = matches.single.identity;
        final binding = await verify(
          identity.sessionId,
          identity.environment,
          identity.instanceId,
          identity,
          elapsed: elapsed,
        );
        if (closing || elapsed.elapsed >= discoveryBudget) {
          throw const InspectionException(
            InspectionErrorCode.captureUnavailable,
            'Session discovery has stopped.',
          );
        }
        return binding;
      });

      var scannedCandidates = <Object>{};
      Future<VfMcpSessionList> listAuthorized({
        Stopwatch? budget,
      }) => admit(() async {
        final elapsed = budget ?? (Stopwatch()..start());
        if (closing) {
          final VfMcpSessionList stopped = (identities: [], truncated: true);
          return stopped;
        }
        final scan = await store.scan();
        scannedCandidates = scan.active
            .where(selection.matches)
            .map((candidate) => (candidate.recordId, candidate.identity))
            .toSet();
        final candidates = scan.active
            .where(selection.matches)
            .take(shortlistLimit + 1)
            .toList();
        var incomplete =
            scan.rejectedCount != 0 || candidates.length > shortlistLimit;
        final bindings = <VfMcpSessionBinding>[];
        for (final candidate in candidates.take(shortlistLimit)) {
          if (closing || elapsed.elapsed >= discoveryBudget) {
            incomplete = true;
            break;
          }
          final identity = candidate.identity;
          try {
            bindings.add(
              await verify(
                identity.sessionId,
                identity.environment,
                identity.instanceId,
                identity,
                elapsed: elapsed,
              ),
            );
          } on InspectionException catch (error) {
            if (error.code != InspectionErrorCode.mcpDenied) incomplete = true;
          } on Object {
            incomplete = true;
          }
        }
        if (closing || elapsed.elapsed >= discoveryBudget) incomplete = true;
        return (
          identities: bindings
              .map((binding) => binding.identity)
              .toList(growable: false),
          truncated: incomplete,
        );
      });

      VfMcpSessionBinding? bound;
      if (!discover) {
        if (sessionId != null) {
          bound = await resolve(sessionId);
        } else {
          final selectionBudget = Stopwatch()..start();
          final initialScan = await store.scan();
          final initialCandidates = initialScan.active
              .where(selection.matches)
              .map((candidate) => (candidate.recordId, candidate.identity))
              .toSet();
          final candidates = await listAuthorized(budget: selectionBudget);
          if (candidates.truncated || candidates.identities.length != 1) {
            return const CommandResult.failure(
              'Could not select one authorized session. Specify --session, --instance, or --env.',
            );
          }
          // Recheck after discovery so a changed descriptor cannot become the
          // bound target between the shortlist and server startup.
          bound = await resolve(
            candidates.identities.single.sessionId,
            budget: selectionBudget,
          );
          final finalScan = await store.scan();
          final finalCandidates = finalScan.active
              .where(selection.matches)
              .map((candidate) => (candidate.recordId, candidate.identity))
              .toSet();
          if (selectionBudget.elapsed >= discoveryBudget ||
              bound.identity != candidates.identities.single ||
              initialScan.rejectedCount != 0 ||
              finalScan.rejectedCount != 0 ||
              initialCandidates.length != scannedCandidates.length ||
              !initialCandidates.containsAll(scannedCandidates) ||
              initialCandidates.length != finalCandidates.length ||
              !initialCandidates.containsAll(finalCandidates)) {
            return const CommandResult.failure(
              'The available sessions changed.',
            );
          }
        }
      }

      // The MCP SDK closes its transport sink at EOF. The CLI owns process
      // stdout and its final flush, so forward frames without closing stdout.
      final output = StreamController<List<int>>(sync: true);
      final forward = stdout.addStream(output.stream);
      try {
        await VfMcpServer.serveRoleAwareStdio(
          projectId: projectId,
          boundSession: bound,
          resolveSession: discover ? resolve : null,
          discoverSessions: discover ? listAuthorized : null,
          input: stdin.transform(
            StreamTransformer<List<int>, List<int>>.fromHandlers(
              handleData: (data, sink) => sink.add(data),
              handleError: (error, stackTrace, sink) {
                closing = true;
                sink.addError(error, stackTrace);
              },
              handleDone: (sink) {
                closing = true;
                sink.close();
              },
            ),
          ),
          output: output.sink,
          config: VfMcpServerConfig(
            toolTimeout: discoveryBudget,
            errorMapper: (error) => error is InspectionException
                ? VfMcpToolError(
                    code: error.code.wireCode,
                    message: 'The requested diagnostic session is unavailable or unauthorized.',
                  )
                : null,
          ),
        );
      } finally {
        closing = true;
        await output.close();
        await forward;
      }
      return const CommandResult.success();
    } on Object {
      return const CommandResult.failure(
        'Could not start MCP for an authorized session in the selected project.',
      );
    }
  }
}
