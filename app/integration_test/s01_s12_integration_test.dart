// SPDX-License-Identifier: AGPL-3.0-only

import '../test/scenarios/s01_s12_acceptance_test.dart' as scenarios;

/// Integration test entry point for the P7.01 S01–S12 end-to-end acceptance
/// matrix (`docs/handoff/01-ROADMAP.md` § P7.01).
void main() {
  scenarios.runS01ToS12AcceptanceSuite();
}
