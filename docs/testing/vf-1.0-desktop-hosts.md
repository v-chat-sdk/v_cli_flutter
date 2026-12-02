# VF 1.0 desktop and CLI hosts

Transfer the checkout, the common candidate evidence packet and the cached dependencies to each qualified desktop host. Use the installed desktop toolchain and an already initialized Flutter SDK. Run from a graphical user session with an evidence path that does not yet exist.

Linux:

```sh
export VF_RELEASE_EVIDENCE=/absolute/path/to/candidate-evidence
./integration_tests/vf1/verify_desktop_host.sh /opt/flutter /tmp/vf-linux-evidence
```

Windows PowerShell:

```powershell
$env:VF_RELEASE_EVIDENCE = 'C:\VF\candidate-evidence'
& .\integration_tests\vf1\verify_desktop_host.ps1 -FlutterSdk 'C:\SDKs\flutter' -Evidence 'C:\VF\windows-evidence'
```

The scripts use that SDK's bundled Dart, resolve the cached workspace lock, compile and execute the standalone CLI from a Unicode working directory, stage unpublished package sources, and exercise a generated consumer. They collect native debug and release build records, debug runner events, a release startup check, inspection permission results, and the common release-verifier output in `host-verification.json` and adjacent logs. Record a rendered interaction with the release window for the full desktop runtime case. Exit 1 reports a failed step and exit 78 records missing qualification. Transfer the entire evidence directory.

The candidate's private descriptor storage uses Darwin opened handles. The Windows and Linux inspection steps record the refusal when they encounter that guard. Windows requires a native opened-handle implementation and a real ACL refusal and crash-recovery witness. Keep those receipts separate. For the newer-stable lane, invoke `run_compatibility.dart` with Dart from the separately selected newer Flutter SDK and set `VF_FLUTTER` to that SDK's launcher.
