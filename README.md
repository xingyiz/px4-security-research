# PX4 remote-security audit artifacts

Reproducible source pins, test instrumentation, evidence, and findings for the PX4 remote-control security review dated 2026-12-04 and expanded on 2026-12-08.

## Repository contents

- `findings.md`: prioritized findings, attacker prerequisites, source paths, impact, and mitigations.
- `audit.md`: reviewed interfaces, trust boundaries, root causes, and proof status.
- `baseline-manifest-2026-12-04.txt`: exact superproject, recursive submodule, and toolchain versions.
- `patches/`: test-only instrumentation applied to exact upstream PX4 commits.
- `reproducers/`: proof source and captured outputs. Logs are evidence, not fresh results.
- `scripts/`: source checkout, pin validation, and the standalone replay-floor proof.

PX4 source clones, worktrees, build products, local toolchains, and generated binaries are intentionally excluded. The repository stores their immutable commit IDs instead.

## Reproduction

Run these steps on an isolated development machine. Commands assume a POSIX shell.

### 1. Clone this repository

```sh
git clone https://github.com/xingyiz/px4-security-research.git
cd px4-security-research
```

Use a clean directory without existing `PX4-Autopilot*` paths.

### 2. Install prerequisites

- Git with submodule and worktree support.
- A C/C++ toolchain, CMake, Python, and the dependencies required by [PX4 development setup](https://docs.px4.io/main/en/dev_setup/dev_env).
- AddressSanitizer support for the memory-safety proofs.
- Disk and network capacity for one recursive PX4 clone and four worktrees.

On macOS, accept the Xcode license before building:

```sh
sudo xcodebuild -license
```

The original environment is recorded in `baseline-manifest-2026-12-04.txt`. Exact toolchain matching is useful but not required for source-path confirmation.

### 3. Recreate and verify the audited trees

```sh
./scripts/bootstrap.sh
./scripts/verify-pins.sh
```

`bootstrap.sh` creates:

| Path | Role |
|---|---|
| `PX4-Autopilot-current-main` | Clean `main` source baseline |
| `PX4-Autopilot-current-release-1.18` | Clean release source baseline |
| `PX4-Autopilot-current-main-test` | Main baseline plus test instrumentation |
| `PX4-Autopilot-current-release-test` | Release baseline plus test instrumentation |

Set `PX4_UPSTREAM` to use a mirror and `JOBS` to control recursive submodule concurrency.

### 4. Run the standalone replay-floor proof

This proof exercises the pinned generated MAVLink verifier without building PX4:

```sh
./scripts/run-static-replay.sh
```

Expected output:

```text
live duplicate: rejected as replay
same frame after restart with stale persisted timestamp: accepted
frame older than persisted replay window: rejected
```

### 5. Run the instrumented MAVLink proofs

Build the main test tree with sanitizers and the added test executable:

```sh
cd PX4-Autopilot-current-main-test
PX4_ASAN=1 make px4_sitl_test
cmake --build build/px4_sitl_test --target mavlink_fuzz_tests --parallel
cd build/px4_sitl_test/rootfs
```

Run the unsigned-heartbeat and unsigned-radio-status proofs:

```sh
../mavlink_fuzz_tests --gtest_filter=MavlinkSigningTest.UnsignedHeartbeatSuppressesDataLinkLoss
../mavlink_fuzz_tests --gtest_filter=MavlinkSigningTest.UnsignedRadioStatusBlocksSignedParameterStream
```

Run the restart replay proof in order from the same `rootfs` directory. The first process creates the deliberately stale persisted state consumed by the second:

```sh
../mavlink_fuzz_tests --gtest_filter=MavlinkSigningTest.SignedParameterReplaySeed
../mavlink_fuzz_tests --gtest_filter=MavlinkSigningTest.CapturedSignedParameterSetReplaysAfterRestart
```

Each command should complete with its named GoogleTest case passing. Compare detailed output with the corresponding files under `reproducers/`.

### 6. Reproduce the release RC overflow

From the audit repository root:

```sh
cd PX4-Autopilot-current-release-test
PX4_ASAN=1 make px4_sitl_test
PX4_ASAN=1 make tests TESTFILTER=rc_tests
```

The vulnerable release proof is expected to terminate under ASan in `st24_decode()` and return nonzero. Compare the stack trace with `reproducers/release-rc-asan.log`. A nonzero result is evidence only when the ASan stack matches that report; unrelated build or test failures are not reproductions.

## Evidence limits

- Runtime logs identify the source commit actually exercised. Findings state where current pins were only reconciled statically.
- ADS-B, Bluetooth, RC over RF, armed flight, non-loopback targets, and physical receivers were not tested.
- Critical deployment findings involving unsecured MAVLink, uXRCE-DDS, or Zenoh follow directly from documented authority and source routing; they are not parser-exploit demonstrations.
- `reproducers/2026-12-04-main-mavlink-asan-build.log` records the later macOS build being blocked before compilation by an unaccepted Xcode license. It is not a successful test result.

## Safety

Run proofs only in SITL or on isolated, disarmed laboratory hardware. Do not transmit test traffic toward operational aircraft or shared RF/network infrastructure.
