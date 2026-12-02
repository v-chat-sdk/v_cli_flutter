# VF 1.0 release evidence

The [case catalog](../../integration_tests/vf1/cases.json) maps each existing GetX finding and the mandatory security, platform, and release checks. The [local verification guide](../../integration_tests/vf1/README.md) documents the evidence format and runners.

Release requires one exact candidate, all P0 passes, P1 passing evidence or an explicit owner decision, and the mandatory platform and credential-custody receipts. P2 scope and available evidence remain visible. Product implementation and portable tests can advance while a physical or external lane is blocked.

Do not use the ordinary SQLite or IndexedDB writer tests to qualify a credential provider. The outstanding credential test must establish that a submitted write cannot recreate the retired generation's exact synthetic slot after termination and restart, that only the retired generation is purged, and that partial cleanup resumes without reopening admission. Provider activation remains disabled without that result.
