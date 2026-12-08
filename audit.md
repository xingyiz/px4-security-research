# PX4 remote security audit ledger

Search date: 2026-12-04

## Baselines

| Baseline | Superproject SHA | MAVLink SHA | pymavlink SHA |
|---|---|---|---|
| `main` | `903f2339a7268d72a83e2f2c02ed326d13d7b4b0` | `4e2d89b80930fcf03b5f55b50adffa43547e1157` | `1aa625b34ee7038b8a34671931ab9c55455197c0` |
| `release/1.18` | `7ce5d79cc96c507d88815bfb5b2711f6a35fe29e` | `f9cb1f9e482977446c3dd953a16368d4834c6aa5` | `5977f44504f01715a44bed44a4601e6c12cef92d` |

Full recursive pins and toolchain: `baseline-manifest-2026-12-04.txt`. Clean source worktrees are `PX4-Autopilot-current-main` and `PX4-Autopilot-current-release-1.18`; test-only changes are isolated in the two `*-test` worktrees.

## Scope and method

Reviewed externally controlled PX4-owned parsing and state transitions for:

- MAVLink over UDP, Ethernet/Wi-Fi, serial telemetry radio, Bluetooth UART, cellular, and Iridium SBD
- MAVLink signing, unsigned exceptions, UDP peer discovery, forwarding, commands, offboard setpoints, RC override, shell, FTP, parameters, missions, payloads, and traffic messages
- uXRCE-DDS and Zenoh network/serial ingress to direct uORB control topics
- PPM, DSM, ST24, SUMD, SBUS, CRSF/ExpressLRS, and GHST RC ingress and telemetry
- GNSS protocols and RTCM, ADS-B/Sagetech traffic, range/flow/vision sensors, DroneCAN/Cyphal, peripheral buses, actuator telemetry, and actuator/output sinks
- board-started Wi-Fi, Bluetooth, NFS, DHCP, and compiled Telnet facilities

Unsecured MAVLink, uXRCE-DDS, Zenoh, physical access, peripheral buses, USB, shell, SD card, and ordinary GNSS/ADS-B spoofing are operator trust positions under `SECURITY_SCOPE.md`. Findings require a signing/control-boundary bypass, a remotely reachable in-tree board default, or memory corruption at an over-air ingress.

## Input/output coverage

| Vector | Control-relevant destination or output | Boundary result |
|---|---|---|
| MAVLink UDP over Ethernet, Wi-Fi, or cellular | Commands, manual/offboard control, missions, parameters, shell, FTP, gimbal/payload; telemetry and replies out | Signing paths audited. Findings `PX4-ML-004`, `002`, `003`, and `005`. |
| MAVLink serial over telemetry radio, Bluetooth, SiK/LoRa, or Iridium SBD | Same handlers; satellite and radio change only the transport | Same MAVLink boundary. Corvon Bluetooth is enabled by default; Iridium parser bounds were reviewed. |
| uXRCE-DDS UDP/serial | Direct `vehicle_command`, setpoints, `actuator_motors`, and `actuator_servos` publication | Deliberately operator-equivalent. Generated fixed-size deserializers ignore payload length; no added authority. |
| Zenoh network | Same direct uORB control topics | Deliberately operator-equivalent. Four-byte CDR sample was accepted as `vehicle_command`; no added authority. |
| RC RF: PPM, DSM, ST24, SUMD, SBUS, CRSF/ELRS, GHST | Manual control and RC-driven modes; CRSF/GHST telemetry out | `PX4-RC-004` remains on `release/1.18`; current main bounds reviewed. |
| GNSS/NMEA/UBX/MTK/SBF/Septentrio/RTCM | Estimator/navigation input; correction data out | Parser lengths and fixed buffers reviewed. False position is documented out of scope; no current over-air memory corruption confirmed. |
| ADS-B/traffic receivers and Sagetech MXS | `transponder_report`; configured Detect-and-Avoid warn/return/land/terminate actions | Phantom traffic is documented out of scope. Sagetech host framing did not yield an RF-reachable memory defect. |
| Optical flow, range, vision, external INS, ESC telemetry | Estimator or actuator-status inputs | Physical-signal spoofing and installed UART/I2C/SPI peripherals are trusted; no separate network listener is used by production wrappers. |
| DroneCAN/Cyphal/UAVCAN and PX4IO | Sensors, commands, firmware update, shell, and actuator output | CAN is an operator-trusted peripheral bus; no native RF/Internet ingress found. |
| NFS, Telnet, DHCP, board networking | Auterion internal NFS; ESP32 DHCP/MAVLink AP | Telnet support is compiled on boards but no automatic NSH Telnet daemon was found. ESP32's published WPA default is a near-range exposure. |
| PWM/DShot/serial ESC, servos, gimbal, camera, payload outputs | Physical control sinks | No independent remote ingress; authority arrives through the rows above. |


## Confirmed findings

| ID | Current affected branch | Boundary | Demonstrated effect | Public patch status |
|---|---|---|---|---|
| PX4-ML-004 | `main`, `release/1.18` | Persistent MAVLink replay floor | Same signed parameter write rejected before restart and accepted after restart | [#29004](https://github.com/PX4/PX4-Autopilot/pull/29004) open |
| PX4-ML-002 | `main`, `release/1.18` | Unsigned `HEARTBEAT` on signed link | Unauthenticated traffic suppressed Commander GCS-loss state | No fix found |
| PX4-ML-003 | `main`, `release/1.18` | Unsigned `RADIO_STATUS` on signed link | Unauthenticated `txbuf=0` blocked signed parameter transfer | No fix found |
| PX4-ML-005 | `main`, `release/1.18` | MAVLink UDP peer selection before frame authentication | One invalid byte redirected all outbound MAVLink traffic | No fix found |
| PX4-RC-004 | `release/1.18` | Shared RC parser union | ST24/SUMD state clobber writes past `rc_decode_buf` | Main fixed; no release backport found |

Detailed attacker model, code excerpts, impacts, and mitigations: `findings.md`.

## Root-cause ledger

### PX4-ML-004: restart replay

- `src/modules/mavlink/mavlink_sign_control.cpp:44-46`: one process-global, volatile per-stream replay table.
- `:73-116`: startup restores a key and one stale timestamp.
- `:119-163,213-230`: persistence occurs on signing configuration changes, not packet acceptance or shutdown.
- `src/modules/mavlink/mavlink/pymavlink/generator/C/include_v2.0/mavlink_helpers.h:232-272`: verification advances the replay floor in RAM.
- Result: reboot discards per-stream high-water marks and reopens the acceptance window down to the provisioning timestamp.

### PX4-ML-002: unsigned safety liveness

- `mavlink_sign_control.cpp:50-55,233-253`: `HEARTBEAT` is accepted without a signature on signed links.
- `mavlink_receiver.cpp:2638-2661`: any sender claiming `MAV_TYPE_GCS` refreshes GCS heartbeat state.
- `:3763-3800`: that state becomes `telemetry_status.heartbeat_type_gcs`.
- `src/modules/commander/Commander.cpp:3044-3057,3126-3140`: Commander clears loss and refreshes its deadline before evaluating the data-link-loss failsafe.

### PX4-ML-003: unsigned link flow control

- `mavlink_sign_control.cpp:50-55,233-253`: `RADIO_STATUS` is accepted unsigned.
- `mavlink_receiver.cpp:2031-2052`: attacker-controlled `txbuf` is copied into radio state.
- `mavlink_main.cpp:1736-1761`: low `txbuf` marks the link critical and reduces its stream-rate multiplier.
- `mavlink_parameters.cpp:510-512,575-576`: parameter transmission stops while the critical flag is set.

### PX4-ML-005: unauthenticated UDP peer replacement

- `mavlink_main.cpp:1229-1235`: an undiscovered UDP peer starts with destination `127.0.0.1`.
- `mavlink_receiver.cpp:4163-4208`: source address selection and replacement happen directly after `recvfrom()`, before parsing, CRC, or signing checks.
- `:4174-4189`: the initial localhost condition tests the old destination rather than the packet source, so any first datagram claims the default peer immediately.
- `mavlink_main.h:463-475,739`: a dynamically discovered peer becomes replaceable after three seconds.
- `mavlink_receiver.cpp:4192-4196`: any nonempty datagram from the selected source refreshes the lease.
- `mavlink_main.cpp:961-968`: all outbound frames use the attacker-selected address.

### PX4-RC-004: shared decoder storage

- Release `src/lib/rc/common_rc.h:14-22` and `common_rc.cpp:4`: DSM, ST24, and SUMD alias one global packed union.
- Release `st24.cpp:125-150`: lengths up to 66 are accepted and `st24_data[_rxlen - 1]` has no index check.
- Release `sumd.cpp:171-219`: receive length is stored in the shared union and repeatedly reread as the write-loop bound.
- Release `src/drivers/rc_input/RCInput.cpp:534-625` and `src/modules/px4iofirmware/controls.cpp:80-91,125-168`: production auto-scan feeds multiple persistent decoders from the same ingress.
- Main commits `32c68d75c82df5a5390db9419fe21d242fe1c4dd` and `73939d4c365be71362f72855e50069fe081cd45b` add ST24 bounds and private/reset SUMD state. They are absent from `release/1.18`.

## Proof status

| Proof | Result | Evidence |
|---|---|---|
| Restart replay, process 1 | Initial signed write accepted; same-process replay rejected; file timestamp stale | `reproducers/main-mavlink-restart-replay-seed.log` |
| Restart replay, process 2 | Exact captured frame accepted after restart | `reproducers/main-mavlink-restart-replay-after-restart.log` |
| GCS heartbeat suppression | State remained connected during attack and became lost after traffic stopped | `reproducers/main-mavlink-heartbeat-failsafe-baseline.log` |
| Radio-status throttling | Zero parameter responses while critical; recovery report restored them | `reproducers/main-mavlink-radio-throttle-baseline.log` |
| MAVLink fuzzing | Reconstructed-frame and raw-datagram targets completed five minutes under ASan | `reproducers/main-mavlink-fuzz-5m.log` |
| UDP peer latch | One invalid byte selected the outbound peer; another replaced it after 3.2 seconds | `reproducers/2026-12-04-mavlink-udp-peer-latch.log` |
| Zenoh truncated CDR | Four-byte sample published a new fixed-size `vehicle_command`; no ASan abort | `reproducers/2026-12-04-zenoh-truncated-cdr.log` |
| Release RC shared state | ASan global-buffer-overflow at release `st24.cpp:147` | `reproducers/release-rc-asan.log:428-485` |

The dynamic MAVLink proofs used the prior main pin `b5f21ea520eb7bc96882e40c312f8207e469fb03`; the RC proof used prior release pin `b880d2557a4a1735b54c9584621351759612a242`. The current audit statically reconciled each root cause to the new pins. The release RC files in the proof path are unchanged.

Current deterministic tests were ported to:

- `PX4-Autopilot-current-main-test/platforms/posix/src/px4/common/mavlink_signing_security_tests.cpp`
- `PX4-Autopilot-current-release-test/platforms/posix/src/px4/common/mavlink_signing_security_tests.cpp`
- `PX4-Autopilot-current-release-test/src/lib/rc/rc_tests/RCTest.cpp`

Current ASan execution is blocked before compilation because the workstation's Xcode license is not accepted. Evidence: `reproducers/2026-12-04-main-mavlink-asan-build.log`. Docker is unavailable because its daemon is not running. Current runtime results are therefore not claimed.

## Public screening

- **Restart replay:** exact public fix [#29004](https://github.com/PX4/PX4-Autopilot/pull/29004) remains open and unmerged. The separate [GHSA-2pf2-4mm4-5583](https://github.com/advisories/GHSA-2pf2-4mm4-5583) race is not this reboot-persistence defect.
- **Unsigned heartbeat/radio status:** PX4 documents both allowlist exceptions and their spoofability. No issue, PR, advisory, or CVE addressing the downstream failsafe suppression or parameter-transfer denial was found.
- **UDP peer latch:** replacement was introduced by [#28518](https://github.com/PX4/PX4-Autopilot/pull/28518). No public fix or report requiring a valid/authenticated frame before peer-state mutation was found.
- **Zenoh/uXRCE truncation:** the prior Zenoh stack-allocation advisory [GHSA-69g4-hcqf-j45p](https://github.com/PX4/PX4-Autopilot/security/advisories/GHSA-69g4-hcqf-j45p) is a different, patched oversized-payload defect. No matching truncated fixed-size deserialization report was found.
- **RC memory corruption:** [#29693](https://github.com/PX4/PX4-Autopilot/pull/29693) and [#29847](https://github.com/PX4/PX4-Autopilot/pull/29847) are merged on main. Neither fix is in current `release/1.18`; no backport, GHSA, or CVE was found.

## Negative results and limitations

- CRSF MSP truncation reuses stale VTX data but neither crosses authority nor corrupts memory.
- CRSF/GHST/SBUS/DSM/ST24/SUMD bounds were reviewed on current main; only the already reported release RC defect remained.
- GNSS, RTCM, ADS-B/Sagetech, optical/range/vision, INS, ESC telemetry, and actuator-facing parsers yielded no additional confirmed over-air control-boundary violation.
- uXRCE and Zenoh fixed-size deserializers accept logically truncated input. Zenoh was exercised, but these peers already have direct actuator/command authority and the proof did not crash PX4.
- Corvon Bluetooth and ESP32 Wi-Fi provide practical near-range access to unsecured MAVLink. They are documented operator-access links; Bluetooth pairing security was not tested on hardware.
- No armed flight, third-party target, non-loopback network target, Bluetooth/RF hardware, or physical receiver was tested.
- The replay proof exercised `PARAM_SET`; other signed mutating messages share the replay state but were not executed.
- The RC proof establishes parser memory corruption from receiver bytes, not end-to-end over-air exploitability or code execution.
