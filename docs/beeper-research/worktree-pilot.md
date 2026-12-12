# Beeper UX worktree pilot

Pilot run on 11 December 2026 (UTC) in `t3/beeper-worktree-pilot`. The app baseline was `fc4e64a8f132b2b7283094c818635a000603162b` from `maintenance/beeper-media-compatibility`. The integration branch is `beeper-ux/integration`.

## Current storage policy

Use the [space check and cleanup checklist](../beeper-parity.md#workspace-storage) before every wave or build. The commands below adapt the pilot setup for reuse. Reuse the serial build directory and caches for later work. Do not create one DerivedData or package copy per delegate. The historical result bundles were removed after verification. Their paths below identify the original runs.

## Serial build recipe on this Mac

Run from the child checkout. Confirm the expected base with `git rev-parse HEAD` and inspect `git status --short --branch` before moving anything or running generators. Read `AGENTS.md`, `.gitmodules`, recursive submodule status and available `CONTRIBUTING.md` files. `Enterprise` was the only app submodule and was uninitialized at `c7e2f8686eed61f1451677c10831b54a4a437bc3`. The separately provisioned T3 SDK checkout had its own `CONTRIBUTING.md` and no submodules. Read `.agents/skills/tests/SKILL.md` for fixture work.

### Verify and link the warmed SDK

Use Bash for the commands below. The source SDK is the parent checkout’s verified, intentionally patched build. Treat it as read-only. Its pinned Rust HEAD is `058d6ce64b4cfa815fc7e4074392243108f5e5a3` and the components version is `26.12.02`.

```bash
set -euo pipefail
shared=/private/tmp/jelement-beeper-worktree-pilot.zsM1Xcq5
python3 Tools/Scripts/check_disk_space.py --growth-gib 12 "$shared"
[[ -d "$shared" && -O "$shared" && ! -L "$shared" ]] || shared=$(mktemp -d /private/tmp/jelement-beeper-worktree-pilot.XXXXXXXX)
pilot=$(mktemp -d "$shared/check.XXXXXXXX")
sdk=$(cd /Users/joshwilcox/Documents/Programming/jelement-w/matrix-rust-components-swift && pwd -P)
helper=Tools/SDKPatches/BeeperFLOE/prepare_sdk.py
export GIT_OPTIONAL_LOCKS=0

# Only for a T3-provisioned real directory. Leave an existing symlink for the helper to check.
if [[ -d matrix-rust-components-swift && ! -L matrix-rust-components-swift ]]; then
  git -C matrix-rust-components-swift rev-parse --show-toplevel HEAD
  [[ $(git -C matrix-rust-components-swift rev-parse --show-toplevel) == "$PWD/matrix-rust-components-swift" ]] || exit 1
  [[ -z $(git -C matrix-rust-components-swift status --porcelain=v1) ]] || exit 1
  mkdir -p .sdk-build
  [[ ! -e .sdk-build/t3-sdk-worktree-pilot ]] || exit 1
  mv matrix-rust-components-swift .sdk-build/t3-sdk-worktree-pilot
fi

python3 "$helper" link --sdk-dir "$sdk" --require-slice simulator --require-slice device > "$pilot/sdk-link.log" 2>&1
python3 "$helper" verify --require-slice simulator --require-slice device > "$pilot/sdk-verify.log" 2>&1
```

The T3-prepared SDK directory was clean at `e80ca8e8f2e1d3de4908219f6a0e34d33fa3d084` and lacked the built Swift package. `prepare_sdk.py link` deliberately refuses to overwrite a real directory. The move keeps that worktree intact for restoration before handback. Keep `project.yml` on `path: matrix-rust-components-swift` so ElementX and ElementCall use the same local package identity.

### Generate the checkout’s project and seed SwiftPM

`swift run tools setup-project` runs Homebrew and Mint installers before SDK verification. The necessary tools and hooks already existed on this Mac, so the pilot ran the helper above and XcodeGen directly. The nested scheme normalizer invokes Swift and needs access to its module cache. On this harness, run XcodeGen through the approved unsandboxed CLI path if the sandbox blocks that cache.

```bash
warm=/Users/joshwilcox/Library/Developer/Xcode/DerivedData/ElementX-cycaxkxbthndogbovehuxueaxwap/SourcePackages
if [[ ! -e "$shared/SourcePackages" ]]; then
  /usr/bin/time -p cp -cR "$warm" "$shared/SourcePackages" > "$pilot/cache-seed.log" 2>&1
fi
/usr/bin/time -p xcodegen generate --spec project.yml > "$pilot/xcodegen.log" 2>&1
plutil -lint ElementX.xcodeproj/project.pbxproj
git status --short
```

Only seed a cache when no shared copy exists and the source is idle. The original APFS copy took 4.69 seconds and reported 2.5 GiB in `du`. The pilot used fresh DerivedData. The former parent output in `/private/tmp/jelement-upstream-build` has since been retired. Serialise later jobs in the shared directory, using unique result and log paths. Reserve the simulator UUID explicitly for install, test and screenshot calls.

### Compile and launch

Use the `UITests` scheme and `Debug` configuration. The existing `JelementFeatureSmokeTests` uses `Application.launchForSmokeTest` and selects fixtures by `UI_TESTS_SCREEN`. The snapshot helper `Application.launch` separately enforces iOS 27.2 and an iPhone 17 or iPad (A16). The pilot host had iOS 27.0 only.

Use the simulator CLI through the approved unsandboxed path on this harness. The pilot selected a dedicated iPhone 17 on the installed runtime.

```bash
xcrun simctl list devices available
xcrun simctl list runtimes
if [[ -s "$shared/sim-uuid.txt" ]]; then
  device=$(cat "$shared/sim-uuid.txt")
  xcrun simctl list devices available | grep -F "Jelement Beeper Worktree Pilot ($device)" || exit 1
else
  device=$(xcrun simctl create 'Jelement Beeper Worktree Pilot' \
    com.apple.CoreSimulator.SimDeviceType.iPhone-17 \
    com.apple.CoreSimulator.SimRuntime.iOS-27-0)
  printf '%s\n' "$device" > "$shared/sim-uuid.txt"
fi
xcrun simctl bootstatus "$device" -b > "$pilot/sim-boot.log" 2>&1

build_args=(-project ElementX.xcodeproj -scheme UITests -configuration Debug
  -destination "platform=iOS Simulator,id=$device" -derivedDataPath "$shared/DerivedData"
  -clonedSourcePackagesDirPath "$shared/SourcePackages" -packageCachePath "$shared/PackageCache"
  -disableAutomaticPackageResolution -skipPackageUpdates
  -parallel-testing-enabled NO -enableCodeCoverage NO -jobs 4)

python3 Tools/Scripts/check_disk_space.py --growth-gib 10 "$shared"
/usr/bin/time -p xcodebuild build-for-testing "${build_args[@]}" \
  -resultBundlePath "$pilot/build.xcresult" > "$pilot/build.log" 2>&1
```

Install the built app and launch it with the mock session selected. Inspect the screenshot for the Chats screen to verify that the fixture rendered. The Debug fixture launch uses a fresh device and requires no account. The other fork smoke fixture names are `jelementSmokeUserProfile`, `jelementSmokeVoiceTimeline`, `jelementSmokeVoiceSummaryTimeline`, `jelementSmokeMediaFilesVoice` and `jelementSmokeVoiceComposer`.

```bash
app="$shared/DerivedData/Build/Products/Debug-iphonesimulator/ElementX.app"
bundle_id=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Info.plist")
/usr/bin/time -p xcrun simctl install "$device" "$app" > "$pilot/direct-install.log" 2>&1
/usr/bin/time -p env SIMCTL_CHILD_UI_TESTS_SCREEN=jelementSmokeSession \
  xcrun simctl launch --terminate-running-process "$device" "$bundle_id" > "$pilot/direct-session-launch.log" 2>&1
/usr/bin/time -p xcrun simctl io "$device" screenshot "$pilot/jelementSmokeSession.png" > "$pilot/direct-session-screenshot.log" 2>&1
```

### Run focused XCTest cases

Use the `.xctestrun` emitted above and a separate result bundle for each invocation. The profile case below passed after the direct install and launch. The first invocation also selected `UITests/JelementFeatureSmokeTests/testChatBackgroundSelectionPersistenceAndCancel`, which covers the mock session’s room navigation and chat background settings.

```bash
test_runs=("$shared/DerivedData/Build/Products"/UITests*.xctestrun)
[[ ${#test_runs[@]} -eq 1 && -f ${test_runs[0]} ]] || exit 1
test_status=0
python3 Tools/Scripts/check_disk_space.py --growth-gib 2 "$shared"
/usr/bin/time -p xcodebuild test-without-building -xctestrun "${test_runs[0]}" \
  -destination "platform=iOS Simulator,id=$device" -parallel-testing-enabled NO \
  -only-testing:UITests/JelementFeatureSmokeTests/testLocalContactOverrideFromUserProfile \
  -resultBundlePath "$pilot/smoke-retry.xcresult" > "$pilot/smoke-retry.log" 2>&1 || test_status=$?
xcrun xcresulttool get test-results summary --path "$pilot/smoke-retry.xcresult" > "$pilot/smoke-retry-summary.json"
printf 'XCTest exit code %s\n' "$test_status"
```

### Restore the child checkout

Check `git status --short` and compare with the starting status. If generation changed tracked files, inspect the diff and restore only the files that changed during this run. When T3 provided a nested SDK worktree, restore it after the build and runtime checks. Check `readlink matrix-rust-components-swift` against `$sdk` before removing the symlink. Shut down the dedicated simulator when finished.

```bash
if [[ -d .sdk-build/t3-sdk-worktree-pilot ]]; then
  [[ -L matrix-rust-components-swift && $(readlink matrix-rust-components-swift) == "$sdk" ]] || exit 1
  unlink matrix-rust-components-swift
  mv .sdk-build/t3-sdk-worktree-pilot matrix-rust-components-swift
  git -C matrix-rust-components-swift status --short --branch
fi
xcrun simctl shutdown "$device"
```

Extract and inspect the attachments. Record the checks and copy reviewed evidence into the feature documentation. Remove only verified, superseded outputs from this run’s `$pilot` directory. Keep the shared packages, DerivedData, simulator reservation and active SDK. Apply the [worktree checks](../beeper-parity.md#workspace-storage) to each completed, failed or cancelled task.

## Pilot evidence

- Checkout `/Users/joshwilcox/.t3/worktrees/jelement-w/t3-60247a92-e28661292f77a772`.
- Artifacts `/private/tmp/jelement-beeper-worktree-pilot.zsM1Xcq5`. The local `SourcePackages`, `PackageCache` and `DerivedData` paths are under that directory.
- Host Apple Silicon, macOS 27.2 (`26B5091g`), Xcode 27.0 (`27A266a`), simulator SDK 27.0, Apple Swift 6.4 (`swiftlang-6.4.0.34.1`). XcodeGen 2.49.0, Sourcery 2.3.0, SwiftGen 6.6.3, SwiftLint 0.65.1, SwiftFormat 0.64.8, Python 3.13.0, Git 2.54.0, Git LFS 3.8.1 and Rust 1.96.0.
- SDK link and verification passed for `ios-arm64-simulator` and `ios-arm64`. The parent SDK HEAD, tracked diff digest and porcelain status matched before and after the build.
- XcodeGen took 1.94 seconds and regenerated a project identical to the tracked files. It warned that `debug` and `release` keys were ignored for IntegrationTests, PreviewTests and UnitTests. The first sandboxed invocation generated the project but failed to normalize schemes because Swift could not write `~/.cache/clang/ModuleCache`. The unsandboxed rerun normalized those schemes successfully. The generated project passed `plutil -lint`.
- Simulator `D2CEFA79-0F69-42BD-BC48-67E730AD0D29`, iPhone 17, iOS 27.0 (`24A434`). Sandboxed `simctl` could not connect to CoreSimulator or open its log. Unsandboxed `simctl` listed runtimes and created the device. First boot took 2 minutes 15 seconds and overlapped the build.
- `build-for-testing` succeeded in 415.61 seconds, from 10:07:18 to 10:14:13 UTC. Xcode resolved `MatrixRustSDK` at the child’s local package path and built `ElementX.app` and the `UITests` runner. The warm-cache build reported no package downloads or resolution errors. SwiftLint emitted baseline warnings, including TODOs and an audio function’s complexity. SwiftGen and Sourcery completed with no tracked file differences. DerivedData used 5.4 GiB after the build. Available disk space was 13 GiB at that point.
- The first XCTest invocation ran for 263.70 seconds and was interrupted while starting up. The simulator installation log recorded a successful UITests runner install. The simulator showed SpringBoard with the runner icon, and Xcode had reported no selected case start by the time it was interrupted. XCTest reported `Testing was canceled` for the runner, so this invocation provides no test-case outcome.
- The built `com.joshwilcox.elementx` installed in 30.85 seconds and `simctl launch` returned process ID `6713` in 28.01 seconds. The 1206 × 2622 screenshot was visually checked and shows the mock Chats screen with four fixture rooms, filters and the tab bar. This verified the fixture at runtime on the dedicated iPhone 17.
- After the direct launch, `testLocalContactOverrideFromUserProfile` passed in 45.23 seconds. The retry took 86.82 seconds overall, from 10:20:46 to 10:22:13 UTC. XCTest reported one test and zero failures. The cause of the first startup stall remains unconfirmed.
- The dedicated simulator was shut down and the original T3 SDK checkout was restored at `e80ca8e8f2e1d3de4908219f6a0e34d33fa3d084`. The app checkout’s only pending change before the documentation commit was this report.

The setup and direct launch were verified on this host using the pinned SDK and a private copy of the warm SwiftPM cache. Repeat verification if the SDK pins, SwiftPM lockfile or simulator runtime changes. A build that starts with empty dependency caches needs its own network and resolution check.

| Evidence | Absolute path |
| --- | --- |
| SDK link and initial verification | `/private/tmp/jelement-beeper-worktree-pilot.zsM1Xcq5/sdk-link.log`, `/private/tmp/jelement-beeper-worktree-pilot.zsM1Xcq5/sdk-verify.log` |
| SDK verification after the build | `/private/tmp/jelement-beeper-worktree-pilot.zsM1Xcq5/sdk-verify-after.log` |
| Cache copy and successful XcodeGen retry | `/private/tmp/jelement-beeper-worktree-pilot.zsM1Xcq5/cache-seed.log`, `/private/tmp/jelement-beeper-worktree-pilot.zsM1Xcq5/xcodegen.log` |
| Simulator sandbox failure and first boot | `/private/tmp/jelement-beeper-worktree-pilot.zsM1Xcq5/sim-sandbox.log`, `/private/tmp/jelement-beeper-worktree-pilot.zsM1Xcq5/sim-boot.log` |
| Build log and result bundle | `/private/tmp/jelement-beeper-worktree-pilot.zsM1Xcq5/build.log`, `/private/tmp/jelement-beeper-worktree-pilot.zsM1Xcq5/build.xcresult` |
| First XCTest invocation, result bundle and summary | `/private/tmp/jelement-beeper-worktree-pilot.zsM1Xcq5/smoke.log`, `/private/tmp/jelement-beeper-worktree-pilot.zsM1Xcq5/smoke.xcresult`, `/private/tmp/jelement-beeper-worktree-pilot.zsM1Xcq5/smoke-summary.json` |
| Direct install, launch and screenshot | `/private/tmp/jelement-beeper-worktree-pilot.zsM1Xcq5/direct-install.log`, `/private/tmp/jelement-beeper-worktree-pilot.zsM1Xcq5/direct-session-launch.log`, `/private/tmp/jelement-beeper-worktree-pilot.zsM1Xcq5/jelementSmokeSession.png` |
| Passing XCTest retry, result bundle and summary | `/private/tmp/jelement-beeper-worktree-pilot.zsM1Xcq5/smoke-retry.log`, `/private/tmp/jelement-beeper-worktree-pilot.zsM1Xcq5/smoke-retry.xcresult`, `/private/tmp/jelement-beeper-worktree-pilot.zsM1Xcq5/smoke-retry-summary.json` |
