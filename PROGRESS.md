# PX4 remote security audit progress

Updated: 2026-12-04

## Status

Repository update, source audit, public-patch screening, and report update are complete. No production fix was made or pushed.

## Current baselines

- `main`: `903f2339a7268d72a83e2f2c02ed326d13d7b4b0`
- `release/1.18`: `7ce5d79cc96c507d88815bfb5b2711f6a35fe29e`
- Clean source: `PX4-Autopilot-current-main`, `PX4-Autopilot-current-release-1.18`
- Test instrumentation: `PX4-Autopilot-current-main-test`, `PX4-Autopilot-current-release-test`
- Recursive pins/toolchain: `baseline-manifest-2026-12-04.txt`

## Findings

1. **PX4-ML-004, High:** volatile MAVLink replay state allows an observed signed state-changing frame to execute again after restart. Public fix [#29004](https://github.com/PX4/PX4-Autopilot/pull/29004) is still open.
2. **PX4-ML-002, High safety impact:** unsigned GCS heartbeats on a signed link suppress `gcs_connection_lost` and the configured data-link-loss action. No fix found.
3. **PX4-ML-003, Medium:** unsigned `RADIO_STATUS(txbuf=0)` marks a signed link critical and blocks authenticated parameter streaming. No fix found; direct flight control is not modified.
4. **PX4-RC-004, High memory-safety impact:** ST24/SUMD shared parser state can write past the global RC buffer on supported `release/1.18`. Public fixes [#29693](https://github.com/PX4/PX4-Autopilot/pull/29693) and [#29847](https://github.com/PX4/PX4-Autopilot/pull/29847) are on `main` but not backported. Over-air reachability is receiver-dependent and untested.
5. **PX4-ML-005, Medium:** MAVLink updates its dynamically discovered UDP peer before frame parsing or signing. A one-byte invalid datagram selected the outbound peer, and another replaced it after the three-second timeout. No fix found.

Full code paths, excerpts, attacker prerequisites, impact bounds, and mitigations:

- `findings.md`
- `audit.md`

## Evidence and verification state

- Prior ASan proof: signed parameter write accepted, same-process replay rejected, identical frame accepted after restart.
- Prior ASan proof: unsigned heartbeat stream suppressed GCS loss until it stopped.
- Prior ASan proof: unsigned radio status blocked signed parameter responses until an unsigned recovery status arrived.
- Prior ASan proof: release RC cross-protocol state produced a global-buffer-overflow in `st24_decode()`.
- Prior MAVLink raw/reconstructed fuzz targets completed five minutes under ASan without another finding.
- UDP peer proof: one invalid byte redirected outbound MAVLink traffic; a second source replaced the peer after 3.2 seconds.
- Zenoh hardening proof: a four-byte CDR encapsulation published a complete fixed-size `vehicle_command`; this adds no authority to an already operator-equivalent Zenoh peer.
- Current root causes were reconciled statically to both updated pins.

Evidence:

- `reproducers/main-mavlink-restart-replay-seed.log`
- `reproducers/main-mavlink-restart-replay-after-restart.log`
- `reproducers/main-mavlink-heartbeat-failsafe-baseline.log`
- `reproducers/main-mavlink-radio-throttle-baseline.log`
- `reproducers/main-mavlink-fuzz-5m.log`
- `reproducers/release-rc-asan.log`
- `reproducers/2026-12-04-mavlink-udp-peer-latch.log`
- `reproducers/2026-12-04-zenoh-truncated-cdr.log`

Current deterministic proofs are ported into both test worktrees. Current compilation is blocked before source compilation by the unaccepted Xcode license; Docker's daemon is unavailable. The failure is recorded in `reproducers/2026-12-04-main-mavlink-asan-build.log`. No current runtime result is claimed.

## Coverage limits

- The expanded matrix in `audit.md` covers MAVLink over IP/radio/Bluetooth/satellite, uXRCE-DDS, Zenoh, every in-tree RC family, GNSS/RTCM, ADS-B, external sensor/INS paths, CAN, board network services, and actuator/output sinks.
- No armed flight, non-loopback remote target, RF hardware, or physical RC receiver was tested.
- Corvon Bluetooth pairing and end-to-end RF reachability were source/documentation reviewed but not exercised.
- RC memory corruption is proven from receiver bytes; over-air exploitation and code execution are not.
- The restart replay proof executes `PARAM_SET`; replay of other mutating signed messages follows the same verifier state but was not dynamically exercised.
