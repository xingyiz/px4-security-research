# PX4 remote security findings

Search date: 2026-12-04. Deployment-risk review expanded: 2026-12-08. No production fixes were made.

## Prioritized summary

| Priority | Severity | ID | Class | Affected current baseline | Control-relevant impact | Status |
|---|---|---|---|---|---|---|
| P0 | Critical | PX4-DEP-001 | Deployment boundary | `main`, `release/1.18` | Any peer reaching unsecured MAVLink receives shell, file, parameter, mission, arm, reboot, and flight-termination authority | As-shipped behavior; deployment blocker |
| P0 | Critical, conditional | PX4-DEP-002 | Deployment boundary | `main`, `release/1.18` | A peer reaching uXRCE-DDS or Zenoh can publish vehicle commands and actuator outputs directly to uORB | Isolate or disable offboard transports |
| P0 | Critical, board-specific | PX4-DEP-003 | In-tree board defaults | `main`, `release/1.18` | ESP32 Wi-Fi, Corvon Bluetooth, and Ethernet defaults can expose unsecured MAVLink to nearby or network peers | Replace production defaults |
| P0 | High/Critical, conditional | PX4-ML-006 | Signing exception | `main`, `release/1.18` | Unsigned traffic reports can trigger configured Hold, RTL, or Land actions; `main` can also terminate flight | Default is Warn; no fix found |
| P1 | High | PX4-ML-004 | Authentication/replay | `main`, `release/1.18` | A captured signed mutating frame executes again after reboot | Open fix [#29004](https://github.com/PX4/PX4-Autopilot/pull/29004); not merged |
| P1 | High, RF reachability hardware-dependent | PX4-RC-004 | Memory safety | `release/1.18` | RC decoder state corruption writes past `rc_decode_buf` | Fixed on `main` by [#29693](https://github.com/PX4/PX4-Autopilot/pull/29693) and [#29847](https://github.com/PX4/PX4-Autopilot/pull/29847), not backported |
| P1 | High | PX4-ML-007 | Key provisioning | `main`, `release/1.18` | A peer can install the first signing key and persistently lock out the legitimate GCS | As-designed provisioning behavior |
| P1 | High | PX4-DEP-004 | Persistence | `main`, `release/1.18` | MAVLink shell or FTP authority can install startup scripts that survive reboot | Remove capabilities or protect writable boot storage |
| P1 | High, physical/reflash | PX4-BOOT-001 | Secure-boot configuration | `main`, `release/1.18` | The example secure-boot key has a publicly committed private key | Must be replaced for production |
| P1 | High safety impact | PX4-ML-002 | Signing exception | `main`, `release/1.18` | Unsigned heartbeats suppress GCS-loss handling and can spoof parachute or Remote ID health state | No fix found |
| P2 | Medium | PX4-ML-003 | Signing exception | `main`, `release/1.18` | Unsigned traffic blocks authenticated parameter transfer | No fix found |
| P2 | Medium | PX4-ML-005 | UDP peer selection | `main`, `release/1.18` | One invalid UDP byte diverts all outbound telemetry and replies | No fix found |

Current pins:

- `main`: `903f2339a7268d72a83e2f2c02ed326d13d7b4b0`
- `release/1.18`: `7ce5d79cc96c507d88815bfb5b2711f6a35fe29e`

PX4 classifies unsecured MAVLink, offboard transports, and physical access as integrator-controlled trust positions. They remain P0/P1 deployment blockers for a national-security threat model even where they are not vendor-scoped vulnerabilities.

## Critical deployment blockers

### PX4-DEP-001 — Unsecured MAVLink grants full operator authority

**Attacker:** any radio, serial, Wi-Fi, Ethernet, cellular, or satellite peer that can reach a MAVLink instance before an authenticated transport or signing key protects it.

**Current source:** PX4's hardening guide states that MAVLink is unauthenticated and unencrypted by default and enumerates shell, arbitrary UART, file, parameter, mission, arm/disarm, flight termination, and reboot access (`docs/en/mavlink/security_hardening.md:5-38`). `MavlinkReceiver::handle_message_serial_control()` forwards `SERIAL_CONTROL` bytes to `MavlinkShell` without a separate capability check (`src/modules/mavlink/mavlink_receiver.cpp:2273-2338`). Commander accepts arm/disarm and flight-termination commands at `src/modules/commander/Commander.cpp:1135-1174`, subject only to normal command and vehicle-state checks.

**Impact:** direct aircraft control and operator-equivalent shell execution. An exposed peer does not need a parser exploit. MAVLink signing authenticates frames but does not encrypt traffic or provide role/capability separation; any holder of the configured key receives the same authority.

**Classification:** documented as-shipped behavior under `SECURITY_SCOPE.md`, not a PX4 vendor-scoped defect. It is nevertheless the highest-priority deployment blocker.

**Mitigation:** provision a unique signing key before enabling any external interface, use an authenticated encrypted transport below MAVLink, and remove shell, FTP, serial passthrough, and other unused operator capabilities from the production build.

### PX4-DEP-002 — Offboard transports bypass MAVLink security

**Attacker:** any peer that can reach the uXRCE-DDS agent/network or an enabled Zenoh endpoint.

**Current source:** uXRCE-DDS subscriptions include `vehicle_command`, `actuator_motors`, `actuator_servos`, manual control, offboard mode, trajectories, and attitude/thrust/torque setpoints (`src/modules/uxrce_dds_client/dds_topics.yaml:131-205`). Zenoh exposes the same classes of control topic (`src/modules/zenoh/dds_topics.yaml:161-239`). The uXRCE vehicle-command service deserializes and publishes directly to uORB (`src/modules/uxrce_dds_client/vehicle_command_srv.cpp:42-57`). Its session key is an identifier, not cryptographic authentication (`src/modules/uxrce_dds_client/module.yaml:41-86`). Auterion FMUv6X defaults configure the Ethernet agent at `10.41.10.1` (`boards/auterion/fmu-v6x/init/rc.board_defaults:6-15`).

**Impact:** direct actuator and flight-command authority without MAVLink signing, target checks, or an external-origin marker. Securing MAVLink does not reduce this exposure.

**Classification:** critical when an adversary can route to the companion network. PX4 documents these transports as operator-equivalent.

**Mitigation:** disable unused transports. Otherwise place the flight controller and agent on a dedicated non-routed link, authenticate access at the agent/network boundary, and prevent payload or maintenance workloads from publishing control topics.

### PX4-DEP-003 — Board defaults expose unsecured control links

**Attacker:** a nearby Wi-Fi or Bluetooth peer, or a peer on a connected Ethernet segment.

**Current source:**

- ESP32 configures SSID and passphrase `px4-esp32`, DHCP, and address `192.168.0.1` (`boards/espressif/esp32/nuttx-config/nsh/defconfig:122-140`), then starts MAVLink UDP port 14550 (`boards/espressif/esp32/init/rc.board_defaults:6-8`).
- Corvon 743v2 binds its onboard Bluetooth UART to MAVLink instance 2 at startup (`boards/corvon/743v2/init/rc.board_defaults:52-61`).
- Ethernet-capable boards can start MAVLink UDP port 14550 with broadcast and dynamic peer discovery; `boards/ark/fmu-v6x/init/rc.board_defaults:8-15` is one shipped example.

**Impact:** these defaults make PX4-DEP-001 reachable over near-range RF or a local network. The ESP32 credential is public. Corvon impact depends on the external Bluetooth module's pairing security, which was not tested.

**Mitigation:** remove the default Wi-Fi AP and Bluetooth binding, disable MAVLink broadcast and dynamic peer discovery, configure fixed authenticated peers, and firewall the flight-controller network.

### PX4-ML-006 — Unsigned traffic reports can command avoidance actions

**Attacker:** a peer that can inject on a MAVLink instance configured as `MAVLINK_MODE_UAVIONIX`, or potentially an RF transmitter whose attached traffic receiver translates attacker-controlled traffic into MAVLink.

**Current source:** `ADSB_VEHICLE` and `COLLISION` are accepted without signing on traffic links (`src/modules/mavlink/mavlink_sign_control.cpp:50-63,233-253`; traffic-link selection is in `src/modules/mavlink/mavlink_main.h:601`). `handle_message_adsb_vehicle()` publishes attacker-controlled position, velocity, heading, and validity flags as `transponder_report` (`mavlink_receiver.cpp:3135-3182`). Detect-and-Avoid turns a conflict into Position Hold, RTL, Land, or flight termination according to `NAV_TRAFF_AVOID` (`src/modules/navigator/DetectAndAvoid/detect_and_avoid.cpp:403-428,500-560`).

**Impact:** a peer without the signing key can cause a configured autonomous flight action. Current `main` supports termination; `release/1.18` supports RTL, Land, and Hold (`src/modules/navigator/navigator_main.cpp:1281-1309`). The default is Warn, so direct control impact requires a nondefault avoidance mode.

**Proof status:** source path confirmed. No ADS-B hardware, traffic receiver, or armed vehicle was exercised.

**Mitigation:** keep `NAV_TRAFF_AVOID` at Warn/Disabled until the traffic path is authenticated and independently validated. For stronger configurations, remove the unsigned exception or terminate traffic data at an authenticated gateway.

## PX4-ML-004 — Signed MAVLink packets replay after reboot

**Attacker:** a network/radio peer that can capture one signed frame and transmit it after PX4 restarts. MAVLink signing authenticates but does not encrypt, so capture does not require the key.

**Current source:**

```cpp
// src/modules/mavlink/mavlink_sign_control.cpp
static mavlink_signing_streams_t global_mavlink_signing_streams = {};

_mavlink_status->signing_streams = &global_mavlink_signing_streams;

// Called for SETUP_SIGNING changes, not accepted packets.
::write(fd, &_mavlink_signing.timestamp, MAVLINK_SECRET_KEY_TIMESTAMP_LENGTH);
```

`MavlinkSignControl::start()` loads only the stored key and provisioning timestamp (`mavlink_sign_control.cpp:73-116`). `write_key_and_timestamp()` is reached on enable, disable, or key replacement (`:119-163,213-230`). It is not called as signed packets are accepted.

The generated MAVLink verifier compares each packet timestamp against `signing_streams`, then advances the stream and signing timestamps only in memory (`src/modules/mavlink/mavlink/pymavlink/generator/C/include_v2.0/mavlink_helpers.h:232-272`). On reboot:

1. `global_mavlink_signing_streams` is zeroed.
2. PX4 reloads the stale on-disk timestamp.
3. A previously accepted frame appears to come from a new stream with a fresh timestamp.
4. Its still-valid signature passes and its payload executes again.

**Proof:** a captured signed `PARAM_SET` changed `COM_DL_LOSS_T` from 10 to 7. The identical bytes were rejected in the same process, the key file timestamp remained unchanged, and a fresh process accepted the frame and repeated the write.

Evidence:

- `reproducers/main-mavlink-restart-replay-seed.log`
- `reproducers/main-mavlink-restart-replay-after-restart.log`

**Impact:** replay of an observed command, parameter write, or protocol operation after a restart, subject to that message's normal state checks. This is replay, not arbitrary forgery.

**Patch status:** public, still unpatched at both current pins. Open PR [#29004](https://github.com/PX4/PX4-Autopilot/pull/29004) identifies the same stale timestamp and adds periodic checkpoints. PX4's [message-signing documentation](https://docs.px4.io/main/en/mavlink/message_signing) also states that the on-disk timestamp normally remains at provisioning time. No CVE/GHSA for this checkpoint bug was found.

**Mitigation:** use an authenticated transport with its own anti-replay protection; rotate the MAVLink signing key after suspected capture; merge/backport a persistent replay-floor fix.

## PX4-ML-002 — Unsigned heartbeats suppress the GCS-loss failsafe

**Attacker:** any peer that can inject MAVLink frames on a signed network or radio link. No signing key is needed.

**Current source:**

```cpp
// mavlink_sign_control.cpp:50-55
static const uint32_t unsigned_messages[] = {
    MAVLINK_MSG_ID_HEARTBEAT,
    MAVLINK_MSG_ID_RADIO_STATUS
};

// mavlink_receiver.cpp:2650-2661
if (same_system || hb.type == MAV_TYPE_GCS) {
    _heartbeat_type_gcs = now;
}

// Commander.cpp:3044-3057
if (telemetry.heartbeat_type_gcs) {
    _vehicle_status.gcs_connection_lost = false;
    _datalink_last_heartbeat_gcs = telemetry.timestamp;
}
```

`CheckHeartbeats()` publishes that unauthenticated liveness bit (`mavlink_receiver.cpp:3763-3800`). Commander declares loss only after the refreshed timestamp exceeds `COM_DL_LOSS_T` (`Commander.cpp:3126-3140`).

**Proof:** one signed heartbeat established the GCS connection. Unsigned `MAV_TYPE_GCS` heartbeats at 2 Hz then held `gcs_connection_lost=false` for six seconds with `COM_DL_LOSS_T=1`. When the unsigned stream stopped, Commander reported GCS loss.

Evidence: `reproducers/main-mavlink-heartbeat-failsafe-baseline.log`.

**Impact:** after the legitimate GCS disappears, an attacker can prevent the configured data-link-loss action from triggering. The resulting flight action depends on the vehicle mode and failsafe parameters. Unsigned heartbeats can also claim healthy parachute or Remote ID state (`mavlink_receiver.cpp:2688-2701`), but those secondary effects were not dynamically exercised.

**Patch status:** unpatched at both pins. The unsigned allowlist is public and documented as a signing limitation, but issue/PR/advisory/CVE searches found no fix or public report connecting it to Commander failsafe suppression.

**Mitigation:** authenticate the transport below MAVLink. Removing `HEARTBEAT` from the unsigned allowlist may break interoperability; the safer code fix is to stop unsigned liveness from driving authenticated safety state.

## PX4-ML-003 — Unsigned radio status blocks authenticated parameter transfer

**Attacker:** any peer that can inject MAVLink frames on a signed link where software radio throttling is enabled. No signing key is needed.

**Current source:**

```cpp
// mavlink_receiver.cpp:2035-2049
status.txbuf = rstatus.txbuf;
_mavlink.update_radio_status(status);

// mavlink_main.cpp:1742-1749
_radio_status_critical = (radio_status.txbuf < RADIO_BUFFER_LOW_PERCENTAGE);

// mavlink_parameters.cpp:510-512
while (... && !_mavlink.radio_status_critical() && send_params()) {}
```

Because `RADIO_STATUS` shares the unsigned allowlist, an attacker can repeatedly report `txbuf=0`. PX4 accepts the frame, marks the link critical, reduces its rate multiplier, and stops parameter responses.

**Proof:** with signing and software throttling active, a signed `PARAM_REQUEST_LIST` produced zero `PARAM_VALUE` responses after an unsigned low-buffer report. An unsigned `txbuf=100` report immediately restored responses.

Evidence: `reproducers/main-mavlink-radio-throttle-baseline.log`.

**Impact:** denial of authenticated parameter download and throttling of variable telemetry and bulk traffic. Direct flight control was not modified.

**Patch status:** unpatched at both pins. PX4 documents that `RADIO_STATUS` is spoofable. Searches found no fix for the downstream parameter-transfer denial and no matching CVE/GHSA.

**Mitigation:** authenticate the transport below MAVLink, or require authenticated provenance before applying radio flow-control state.

## PX4-ML-005 — Invalid UDP datagrams hijack the outbound peer

**Attacker:** any network peer that can send a UDP datagram to a dynamically discovered MAVLink UDP instance. A MAVLink frame, valid CRC, or signing key is not required.

**Current source:**

```cpp
// mavlink_main.cpp:1229-1235 — default destination, still undiscovered
if (!_src_addr_initialized) {
    inet_aton("127.0.0.1", &_src_addr.sin_addr);
}

// mavlink_receiver.cpp:4163-4208 — runs immediately after recvfrom()
if (!_mavlink.get_client_source_initialized()) {
    if ((stime != 0 && (hrt_elapsed_time(&stime) > 3_s))
        || (srcaddr_last.sin_addr.s_addr == htonl(localhost))) {
        srcaddr_last.sin_addr.s_addr = srcaddr.sin_addr.s_addr;
        srcaddr_last.sin_port = srcaddr.sin_port;
        _mavlink.set_client_source_initialized();
    }
} else if (nread > 0 && _mavlink.client_source_can_be_replaced()) {
    srcaddr_last.sin_addr.s_addr = srcaddr.sin_addr.s_addr;
    srcaddr_last.sin_port = srcaddr.sin_port;
    _mavlink.set_client_source_initialized();
}
```

Peer selection occurs before `mavlink_frame_char()` and `check_frame()` at `mavlink_receiver.cpp:4217-4257`. The initial localhost test checks the old/default destination, not the received source, so the default `127.0.0.1` value lets any first datagram claim the peer immediately. For a discovered peer, `client_source_can_be_replaced()` permits replacement after three seconds (`mavlink_main.h:463-475,739`). Matching-source garbage also refreshes that deadline at `mavlink_receiver.cpp:4192-4196`. Every outgoing frame is then sent to the selected address with `sendto()` (`mavlink_main.cpp:961-968`).

**Proof:** a MAVLink UDP instance listened on port 14666. A socket on source port 14668 sent the single non-MAVLink byte `00` and received a 27-byte PX4 MAVLink frame. After 3.2 seconds, source port 14669 sent the single byte `ff`, PX4 logged `new partner IP: 127.0.0.1:14669`, and that socket received a 16-byte PX4 frame.

Evidence: `reproducers/2026-12-04-mavlink-udp-peer-latch.log`.

**Impact:** an attacker can indefinitely divert signed telemetry, command acknowledgements, parameter/mission responses, and shell/FTP responses by sending one byte at intervals shorter than three seconds. Signed commands from the legitimate GCS are still parsed, so this is bidirectional link denial and disclosure, not command forgery or direct flight takeover.

**Patch status:** affects both current pins. The replacement behavior was added by merged [#28518](https://github.com/PX4/PX4-Autopilot/pull/28518); no issue, PR, advisory, or CVE that authenticates peer replacement was found.

**Mitigation:** configure a fixed partner with `mavlink -t`, firewall UDP by source, or use an authenticated transport/VPN. The code fix is to update peer state only after a frame passes CRC and, when active, signature validation.

## PX4-RC-004 — Shared RC decoder state corrupts memory on `release/1.18`

**Attacker:** potentially a nearby RC transmitter whose receiver forwards attacker-influenced bytes into PX4's shared RC UART. The parser memory corruption is confirmed; end-to-end over-air reachability depends on the receiver/protocol and was not tested on hardware.

**Release source:**

```cpp
// src/lib/rc/common_rc.h:14-22
union {
    dsm_decode_t dsm;
    ReceiverFcPacket _strxpacket;
    ReceiverFcPacketHoTT _hottrxpacket;
};

// st24.cpp:140-150 — no index bound in release/1.18
_rxpacket.st24_data[_rxlen - 1] = byte;
_rxlen++;

// sumd.cpp:195-207 — loop bound can be overwritten by a sibling decoder
_rxpacket.sumd_data[_rxlen] = byte;
_rxlen++;
if (_rxlen <= (_rxpacket.length * 2)) { ... }
```

Decoder state persists while the receive storage aliases the same global union. `RCInput` rotates protocols (`src/drivers/rc_input/RCInput.cpp:534-625`), and PX4IO feeds one byte stream to DSM, ST24, and SUMD (`src/modules/px4iofirmware/controls.cpp:80-91,125-168`). A sibling decoder can therefore overwrite the length field while ST24 or SUMD remains mid-frame:

- ST24 resumes with a corrupted completion condition and writes beyond `st24_data[64]`.
- SUMD reads its channel count back from the shared union; another decoder can raise it and drive writes up to 255 bytes beyond the object.

**Proof:** ASan reported a one-byte global-buffer-overflow in `st24_decode()` immediately after the 71-byte `rc_decode_buf`. Evidence: `reproducers/release-rc-asan.log:428-485`. The current `release/1.18` files are unchanged from that proof's pin in the affected paths.

**Impact:** flight-controller memory corruption and a demonstrated process abort. Code execution or controlled flight takeover was not demonstrated.

**Patch status:** public and fixed on `main` by commits `32c68d75c82df5a5390db9419fe21d242fe1c4dd` ([#29693](https://github.com/PX4/PX4-Autopilot/pull/29693)) and `73939d4c365be71362f72855e50069fe081cd45b` ([#29847](https://github.com/PX4/PX4-Autopilot/pull/29847)). Neither commit is an ancestor of the current supported `release/1.18` pin, and no backport PR, CVE, or GHSA was found.

**Mitigation:** backport both fixes to `release/1.18`; do not rely on protocol auto-scan as an isolation boundary.

## High-priority hardening findings

### PX4-ML-007 — First signing-key provisioning can be hijacked

**Attacker:** any MAVLink peer that reaches an unarmed vehicle before the legitimate signing key has been installed.

**Current source:** when signing is inactive, `SETUP_SIGNING` accepts and installs a nonblank key without an existing signature (`src/modules/mavlink/mavlink_sign_control.cpp:119-163`). The key and timestamp are persisted (`:213-229`), and configuration changes are rejected only while armed (`src/modules/mavlink/mavlink_main.cpp:1255-1265`). PX4 documents that an attacker can provision the first key and force physical recovery (`docs/en/mavlink/security_hardening.md:49-69`).

**Impact:** persistent, exclusive MAVLink access for the attacker and denial of the legitimate GCS until the key storage is removed or repaired. This does not add authority while the link is already unsecured, but it converts temporary access during commissioning into durable lockout.

**Mitigation:** install a unique per-aircraft key offline before powering any radio or network interface, then verify that unsigned control and replacement-key attempts are rejected.

### PX4-DEP-004 — MAVLink operator access can persist through boot scripts

**Attacker:** a peer with unsecured MAVLink access or a compromised valid signing key.

**Current source:** MAVLink FTP can create and write files within `PX4_STORAGEDIR` after traversal checks (`src/modules/mavlink/mavlink_ftp.cpp:654-728,1357-1388`). On NuttX that storage maps to the board root (`platforms/common/include/px4_platform_common/defines.h:66-67,102-106`). Startup sources `rc.txt` in place of normal startup and later sources `extras.txt` when present (`ROMFS/px4fmu_common/init.d/rcS:174-177,704-708`).

**Impact:** operator-equivalent access can install commands that survive reboot. This is not the previously fixed FTP path-traversal vulnerability; it is a composition of intended file access and writable startup scripts.

**Mitigation:** remove MAVLink shell/FTP from the deployment build when unused, prevent remote writes to startup storage, and verify production boot policy independently of firmware signature verification.

### PX4-BOOT-001 — In-tree secure boot uses a public test key

**Attacker:** a party with bootloader, wired reflash, or equivalent firmware-installation access.

**Current source:** the FMUv6X secure-boot board variant references `Tools/test_keys/key0.pub` (`boards/px4/fmu-v6x/bootloader_secureboot.px4board:4-7`), and `Tools/test_keys/test_keys.json` contains the matching private Ed25519 test key. PX4's secure-boot documentation explicitly requires replacing it (`docs/en/advanced_config/bootloader_secure_boot.md:47-55,73-80,96-124`).

**Impact:** deploying the example unchanged does not establish OEM firmware authenticity; anyone with the public test private key can sign an accepted image. Source alone does not establish remote or RF reachability.

**Mitigation:** generate and protect an organization-controlled production key, rebuild bootloader and firmware, verify rejection of test-key and unsigned images, and lock debug and reflash paths.


## Additional hardening observations and negative results

- Zenoh accepts a four-byte CDR encapsulation as a complete fixed-size topic: `uorb_subscriber.hpp:76-127` checks only `len >= 4`, then calls unbounded `dds_stream_read()`. A four-byte sample published a new 64-byte `vehicle_command` in the runtime proof (`reproducers/2026-12-04-zenoh-truncated-cdr.log`). The uXRCE generated deserializers similarly ignore the callback's payload length (`Tools/msg/templates/ucdr/msg.h.em:161-182`). These need hardening, but a peer on either transport already has the direct authority described in PX4-DEP-002.
- The truncated CRSF MSP write reuses stale VTX bytes, but grants no authority beyond the RC/VTX sender and does not corrupt memory. Ordinary correctness bug.
- GNSS spoofing and ordinary phantom traffic remain false-sensor-input hazards. No additional current PX4-owned parser memory defect was confirmed.
- Iridium SBD, cellular, SiK/LoRa telemetry modems, and other serial radios carry the same MAVLink boundary. No second PX4 radio protocol sits below it.
- Telnet support is compiled on some boards, but no automatic NSH Telnet daemon was found.
- Current `main` includes CRSF variable-length bounds contracts and the ST24/SUMD shared-buffer fixes.
