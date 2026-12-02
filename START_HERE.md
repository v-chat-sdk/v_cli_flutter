# Start or resume VF development

The internal MVP is complete. [STATUS.md](STATUS.md) records the 78 accepted cases and deferred evidence. The [MVP execution specification](docs/designs/v_cli_flutter/v_cli_flutter.md#detailed-implementation-plan) retains the historical task graph and checks.

Read [AGENTS.md](AGENTS.md), [ARCHITECTURE.md](ARCHITECTURE.md), [DECISIONS.md](DECISIONS.md), [PLAN.md](PLAN.md), and the relevant package READMEs. For current scope, use the [VF 1.0 concepts brief](docs/designs/vf_ecosystem/concepts_brief.md), [roadmap](ROADMAP.md), and [acceptance policy](docs/designs/vf_ecosystem/vf-1.0-acceptance.md). The [independent concepts review](docs/designs/vf_ecosystem/reviews/concepts/synthesis.md) is complete. The owner approved section-by-section drafting, and [Section 1](docs/designs/vf_ecosystem/design_draft.md) awaits review.

After final design approval and explicit implementation authorization, use the reviewed VF 1.0 task graph and the saved `CodexImplement` profile in the existing Paseo project. The lead integrates evidence in dependency order and updates [STATUS.md](STATUS.md). Keep Flutter 3.50.0 and Dart 3.14.0 fixed. Use Playwright Web and the existing iOS simulator for the current milestone. Keep broader host and target checks in their assigned lanes.

Git commits, worktrees, SDK and tooling changes, external setup, and publication have their own authorization requirements.
