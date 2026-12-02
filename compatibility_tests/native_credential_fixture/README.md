# Synthetic iOS Keychain fence fixture

`FenceFixture.xcodeproj` is an isolated iOS app. Xcode supplies the application identifier and expands the sole Keychain group to `$(AppIdentifierPrefix)$(PRODUCT_BUNDLE_IDENTIFIER).probe`. The fixture passes that exact group to each Keychain call and isolates the service name with a fresh UUID. Receipts contain OSStatus codes.

## Simulator

Select an already booted simulator. The runner uses Xcode's simulator signing workflow and checks the generated simulator entitlements before installation.

```sh
bash compatibility_tests/native_credential_fixture/run_simulator.sh \
  "$VF_IOS_SIMULATOR" "$VF_EVIDENCE_ROOT/ios-keychain-simulator"
```

The iOS 18.2 run passed. Two concurrent update-only requests using the same old token produced one success and one `errSecItemNotFound`. The next process retired two synthetic slots and removed the first. The runner then terminated it. A fresh process refused the old token for both slots, purged the remaining slot, and verified that the unrelated control in the same synthetic group survived until explicit cleanup.

## Physical device

Use a development provisioning profile from the selected Apple team for an isolated bundle ID under `com.example.vf.synthetic.*`. The profile must cover the chosen phone and the private `.probe` group. Enable Developer Mode, pair and unlock the phone. Set `VF_FIXTURE_PROFILE` to the existing profile's name and `VF_FIXTURE_TEAM` to its team identifier. Choose a fresh build output directory.

```sh
xcodebuild -project compatibility_tests/native_credential_fixture/FenceFixture.xcodeproj \
  -target FenceFixture -configuration Debug -sdk iphoneos \
  PRODUCT_BUNDLE_IDENTIFIER="$VF_FIXTURE_BUNDLE_ID" DEVELOPMENT_TEAM="$VF_FIXTURE_TEAM" \
  CODE_SIGN_IDENTITY="Apple Development" PROVISIONING_PROFILE_SPECIFIER="$VF_FIXTURE_PROFILE" \
  CONFIGURATION_BUILD_DIR="$VF_FIXTURE_BUILD"
bash compatibility_tests/native_credential_fixture/run_device.sh \
  "$VF_IOS_PHYSICAL" "$VF_FIXTURE_BUILD/FenceFixture.app" "$VF_EVIDENCE_ROOT/ios-keychain-device"
```

Expect exit 0 with three matching phase receipts and process termination between phases. The runner checks the signed bundle ID and entitlements, launches only the selected synthetic app and copies only its UUID-specific status files. The available local profiles cover other bundle IDs. Physical execution and qualification of the actual application provider remain open. The fixture demonstrates update-only Keychain behavior. A production provider still needs a durable owner that prevents a stale operation from adding a missing slot, plus the full approved held-write and cleanup witness.

[Apple Keychain access groups](https://developer.apple.com/documentation/security/sharing-access-to-keychain-items-among-a-collection-of-apps/) · [Xcode capability setup](https://developer.apple.com/documentation/xcode/configuring-keychain-sharing?changes=_7)
