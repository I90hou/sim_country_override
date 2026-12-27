# SIM Country ISO Override

A lightweight KernelSU module that overrides the SIM country ISO value reported by Android's `getSimCountryIso()` API.

## Project Overview

SIM Country ISO Override is a local Android system customization module for KernelSU. It sets Android's per-slot CarrierConfig override key `sim_country_iso_override_string` for one or more configured SIM slots. On Android builds that honor this key, the override changes the SIM country ISO value reported by the platform telephony API (`TelephonyManager.getSimCountryIso()` and platform lookups backed by the same key).

The module is written entirely in shell and ships a local WebUI page. It can switch the override automatically based on whether one or more configured Android packages are active. When a configured country code is empty, the module restores the state recorded before its first write. It records the original CarrierConfig override state before changing anything and restores it on disable, stop, or uninstall.

This is a narrow, auditable tool for local customization. It is not a hooking framework, does not patch applications, and does not modify SIM or network identity data.

## Features

- App-triggered override of the platform SIM country ISO override key for selected SIM slots (0-3).
- Multiple target package names with one consistent active/inactive rule.
- Configurable `ACTIVE_CODE` and `INACTIVE_CODE` values using manually entered two-letter ISO 3166-1 alpha-2 country codes; empty values mean "use the SIM's original system default".
- Records the original CarrierConfig override state per slot before the first write:
  - originally unset: restores with `cmd phone cc clear-values -s <slot>`;
  - originally set to a value: writes the original value back with `cmd phone cc set-value -p sim_country_iso_override_string <value>`.
- Event-driven daemon using `logcat -b events`, plus a configurable low-frequency reconciliation interval.
- Single-instance daemon, local log with 1 MB rotation, and persisted status/last-result file.
- Local KernelSU WebUI for status, configuration, logs, enable/disable, restart, and uninstall.
- Fast WebUI configuration loading: the form is filled from a lightweight `config-json` CLI command while live status and logs refresh asynchronously.
- No Android app, no network communication, no telemetry, and no additional Android permissions.

## How It Works

1. `service.sh` starts `bin/sim_country.sh start` after boot completes.
2. The single background daemon `bin/sim_countryd.sh` reads `/data/adb/sim_country_override/config.conf` with a whitelist parser and listens to Android event-log tags:
   `wm_set_resumed_activity`, `wm_resume_activity`, `am_proc_start`, `am_proc_died`, `am_kill`, `am_freeze`, `am_unfreeze`, `screen_toggled`.
3. Package state is evaluated as follows:
   - **active**: any configured target package is in the foreground (screen on, `topResumedActivity`, process alive and not frozen), or any configured target package's main process is alive and not frozen;
   - **inactive**: all configured target package processes have ended or are frozen, or no target packages are configured.
4. For the resulting state, the daemon applies `ACTIVE_CODE` or `INACTIVE_CODE` with:
   `cmd phone cc set-value -s <slot> -p sim_country_iso_override_string <code>`
   If the desired code is empty, it restores the recorded original state for that slot instead of writing an empty string or `null`.
5. Before the first write to a slot, the daemon records the slot's current `sim_country_iso_override_string` value in `/data/adb/sim_country_override/original_override.conf`. The record distinguishes "originally unset" from "originally set to a specific value".
6. A timer in the same `read -t` loop triggers periodic reconciliation (`RECHECK_SEC`, default 10 seconds) to recover from missed events and to detect drift with `cmd phone cc get-value`.

The implementation does **not** inject code into app processes or hook methods. It uses the Android framework's own CarrierConfig override mechanism and the `cmd phone cc` system command. It only reads or writes the single key `sim_country_iso_override_string`. It does not use `getSimOperator()`, MCC/MNC, IMSI, ICCID, IMEI, phone numbers, subscription records, APN settings, or network registration commands.

## What This Module Does Not Do

- Does not modify the physical SIM card or SIM card contents.
- Does not intentionally modify `getSimOperator()` or MCC/MNC values.
- Does not read or modify IMSI, ICCID, phone numbers, or IMEI.
- Does not change carrier subscription information, actual mobile network registration, cellular authentication, APN configuration, baseband, or modem behavior.
- Does not patch applications or force every app to use `getSimCountryIso()`.
- Does not change IP address, network location, GPS, locale, timezone, or other regional signals.
- Does not provide anonymity, hide the real carrier, or guarantee that an application reports or recognizes a different region.
- Does not modify the system partition, Framework, or kernel, and does not include an Android app.
- Does not perform network requests, telemetry, analytics, or update checks.

## Requirements

- A rooted Android device with KernelSU (tested with KernelSU 3.3.2).
- Android system commands used by the module:
  - `cmd phone cc get-value`, `set-value`, `clear-values`
  - `cmd activity isfrozen`
  - `dumpsys power`, `dumpsys activity activities`, `pidof`, `logcat`
- A shell environment compatible with `/system/bin/sh` (mksh-style syntax; the module avoids bash-only features).
- Host-side packaging: `sh` and `zip` (optional `adb` for `./build.sh install`).
- No Android permissions, Google services, or additional apps are required.

Verified compatibility is limited to one Android 17 / KernelSU 3.3.2 test device. Other Android versions, ROMs, OEM telephony implementations, and root solutions (including Magisk and APatch) are untested.

## Installation

1. Build or obtain the module ZIP. From the repository root:

   ```sh
   ./build.sh
   ```

   This creates `dist/sim_country_override-v2.0.3.zip` containing `module.prop`, `config.conf`, scripts, `bin/`, `webroot/`, `README.md`, and `LICENSE`.

2. In KernelSU Manager, open **Modules > Install from storage**, select the ZIP, and reboot. Alternatively, run `./build.sh install` with `ADB_DEVICE=<device-serial>` and `adb` available, or manually unpack the ZIP into `/data/adb/modules/sim_country_override` with `service.sh`, `action.sh`, `uninstall.sh`, `bin/sim_country.sh`, and `bin/sim_countryd.sh` executable.

3. On first start the module:
   - creates `/data/adb/sim_country_override/` and copies the default configuration to `/data/adb/sim_country_override/config.conf`;
   - records each selected slot's original override state before its first write;
   - with the default empty configuration, binds no app and writes no country code override.

4. Check the result with `sh /data/adb/modules/sim_country_override/bin/sim_country.sh status`.

## Configuration

Configuration file: `/data/adb/sim_country_override/config.conf` (created from the module's `config.conf` on first run). The module parses the file line by line with a whitelist; it never sources the file.

| Key | Default | Accepted values | Behavior |
| --- | --- | --- | --- |
| `TARGET_PACKAGES` | `""` (empty) | Space- or comma-separated Android package names; each name is validated as `^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z][A-Za-z0-9_]*)+$` when set via `set-config` or WebUI | Packages used to determine active/inactive state. Empty means no app is bound and no country code override is written. |
| `SIM_SLOTS` | `"1"` | One or more of `0`, `1`, `2`, `3` (space- or comma-separated) | SIM slots whose `sim_country_iso_override_string` override is managed. Only select slots that exist on the device; invalid slots fail and are reported. |
| `ACTIVE_CODE` | `""` (empty) | Two-letter ISO 3166-1 alpha-2 country code (`^[a-z]{2}$`), or empty | Override value while the target state is active. Uppercase input is normalized to lowercase. Empty restores the recorded original state. |
| `INACTIVE_CODE` | `""` (empty) | Two-letter ISO 3166-1 alpha-2 country code (`^[a-z]{2}$`), or empty | Override value while the target state is inactive. Uppercase input is normalized to lowercase. Empty restores the recorded original state. |
| `RECHECK_SEC` | `10` | Integer from `1` to `300` | Fallback reconciliation interval in seconds. |

Notes:

- Country codes are entered manually; there is no preset dropdown. The modules validates the format `[a-z][a-z]` and does not verify whether a code is a currently assigned ISO country code.
- Empty `ACTIVE_CODE` or `INACTIVE_CODE` never writes an empty string, `null`, or a placeholder country code. It restores the slot's recorded original state.
- Configuration changes made through `set-config` or the WebUI are validated first, backed up to `config.conf.bak`, written atomically, and followed by a daemon restart. Manually editing `config.conf` requires running `sim_country.sh restart` to apply it.
- Before the first use, inspect the current override with `cmd phone cc get-value -s <slot> sim_country_iso_override_string`. If another tool or prior configuration has set this key, the module records that current value as the original state. To establish an unset baseline, clear the slot's CarrierConfig overrides first, then start the module; note that `clear-values` clears all CarrierConfig overrides for that slot (see Limitations).

## Usage

### WebUI

Open KernelSU Manager > Modules > **SIM Country ISO Override** > WebUI. The page provides:

- Status: module enabled/disabled, daemon running/not running, screen state, top package, target app state, per-package state, last apply result, and each configured or recorded slot's current value and original state.
- Configuration: active country code, inactive country code, target package names, SIM slot checkboxes 0-3, and reconcile interval.
- Actions: save and apply, restore defaults, enable/disable module, restart daemon, refresh log, and uninstall module.
- Log panel: recent daemon log lines (default 60 lines).

The WebUI runs inside KernelSU's local WebUI and invokes the module's CLI through `window.ksu.exec`; it does not access the network. On page load it first calls `config-json` to populate the configuration form without waiting for system status commands, then loads live status and the log panel asynchronously.

### Command Line

```sh
CLI=/data/adb/modules/sim_country_override/bin/sim_country.sh

sh $CLI start                 # start the daemon
sh $CLI stop                  # stop the daemon (restores original state when modified)
sh $CLI restart               # stop then start
sh $CLI enable                # enable module and start daemon
sh $CLI disable               # stop daemon and create disable marker (restores original state when modified)
sh $CLI status                # human-readable status, slot values, original state, recent log
sh $CLI status-json           # JSON status used by the WebUI
sh $CLI config-json           # lightweight JSON configuration used to render the WebUI form
sh $CLI log 80                # show the last 80 log lines
sh $CLI get-config            # print current configuration
sh $CLI set-config 'TARGET_PACKAGES=com.android.settings com.android.deskclock' 'ACTIVE_CODE=us' 'INACTIVE_CODE=' 'SIM_SLOTS=1' 'RECHECK_SEC=10'
sh $CLI baseline              # show recorded original CarrierConfig override state
sh $CLI restore               # restore all recorded slots to their original state
sh $CLI uninstall             # stop, restore, remove data and module directory
sh $CLI version               # print version
```

Examples of `set-config` validation:

- `ACTIVE_CODE=us` is accepted; `ACTIVE_CODE=US` is normalized to `us`; `zzz`, `u1`, or `cn extra` are rejected.
- Leaving a code empty (`ACTIVE_CODE=`) restores the original state when applied.
- `SIM_SLOTS` must contain at least one of `0` to `3`.
- `RECHECK_SEC` must be an integer from `1` to `300`.

## Disable and Uninstallation

- **Disable (keep installed)**: run `sh $CLI disable` or use the WebUI toggle. This stops the daemon, restores the recorded original state if the module has modified an override (including after a daemon restart or reboot), and creates `/data/adb/modules/sim_country_override/disable` so `service.sh` does not start the daemon at boot. Re-enable with `sh $CLI enable`.
- **Stop temporarily**: `sh $CLI stop` stops the daemon and restores the original state if the module has modified an override. Start again with `sh $CLI start`.
- **Uninstall from KernelSU Manager**: KernelSU runs the module's `uninstall.sh`. The script stops the daemon, restores each recorded slot using `clear-values` (originally unset) or `set-value` with the recorded original value (originally set), and removes `/data/adb/sim_country_override/`.
- **Uninstall from CLI/WebUI**: `sh $CLI uninstall` stops the daemon, restores the recorded original state, deletes the data directory, and removes the module directory when run from the standard module path.
- **Manual recovery**: if the module or its data was removed unexpectedly, inspect `/data/adb/sim_country_override/original_override.conf` (if present) or the slot's known original state:
  - originally unset: `cmd phone cc clear-values -s <slot>`;
  - originally a value: `cmd phone cc set-value -s <slot> -p sim_country_iso_override_string <original-value>`.

Warning: `cmd phone cc clear-values -s <slot>` removes **all** CarrierConfig overrides for that slot, not only `sim_country_iso_override_string`. Use it only when the slot has no other overrides you need to preserve.

## Privacy

The following statements are based on inspection of the files in this repository:

- **No network communication**: the module scripts and WebUI contain no `curl`, `wget`, HTTP client, socket, or remote download/upload code.
- **No telemetry, analytics, or data collection**: there is no analytics SDK, crash reporter, update checker, or tracking endpoint.
- **No Android permissions or hidden app**: the module is KernelSU shell scripts plus an inline HTML/JavaScript WebUI; it declares no Android app permissions.
- **Local data only**: configuration, status, logs, and the original override record are stored under `/data/adb/sim_country_override/` and are not transmitted anywhere.
- **What local logs may contain**: daemon log lines include timestamps, target package names, the current top package name, state transitions, SIM slot numbers, configured country codes, process IDs, and command results. They do not log IMSI, ICCID, IMEI, phone numbers, or real MCC/MNC values.
- **Original state record**: `original_override.conf` stores only the existence and value of the `sim_country_iso_override_string` CarrierConfig override for selected slots, plus a timestamp.
- **No hardcoded identifiers**: the repository contains no device serial numbers, IMSI/ICCID/IMEI values, phone numbers, private IP addresses, personal paths, or personal test data.
- **No remote script execution**: `uninstall.sh` and the configuration parsers do not source or execute user-editable configuration values; values are parsed line by line and validated before use.

If you share logs publicly, review them first because package names and timestamps may be sensitive in your environment.

## Compatibility

Tested (limited validation) on one Android 17 / KernelSU 3.3.2 device:

- `cmd phone cc get-value`, `set-value -p`, and `clear-values` were exercised on that device during earlier validation; the v2.0.3 check re-ran a read-only `get-value` check, which returned `STRING ""` for slot 1 with exit code 0.
- `cmd activity isfrozen`, `dumpsys power` (`mWakefulness=Awake`), `dumpsys activity activities` (`topResumedActivity=`), `pidof`, and `logcat -b events` are used as described above.
- `cmd phone cc` slot semantics (invalid slot returns a non-zero exit code, `set-value` with empty string or `null` creates explicit entries rather than clearing) were observed on the test device.
- The daemon's apply, forced-kill/restart, restore-on-stop, and stale-PID handling were validated in an isolated fake-command environment on the test device without changing real CarrierConfig data.

Not tested or not guaranteed:

- Other Android versions, custom ROMs, OEM telephony stacks, and KernelSU versions.
- Magisk or APatch (the module relies on KernelSU paths and behavior).
- Whether a specific third-party app calls `getSimCountryIso()` or uses other region signals.
- Whether the telephony framework reloads the changed CarrierConfig value immediately for every app/process.
- Automated end-to-end verification of `getSimCountryIso()` inside a third-party app, and WebUI interaction inside KernelSU's embedded WebView (the page script was syntax-checked and CLI outputs were checked; this audit did not perform automated WebView click testing).

## Limitations

1. **CarrierConfig scope**: the module only changes the `sim_country_iso_override_string` CarrierConfig override key. It does not alter SIM identity, carrier subscription, MCC/MNC, IMSI, ICCID, IMEI, phone numbers, APN, or network registration.
2. **`clear-values` side effect**: `cmd phone cc` has no documented command to delete only `sim_country_iso_override_string`. Restoring an originally unset slot calls `clear-values -s <slot>`, which clears all CarrierConfig overrides for that slot. If other tools set unrelated CarrierConfig overrides on that slot, they will also be removed.
3. **Baseline interpretation**: `get-value` returning `""` or `null` is recorded as "originally unset". If an external tool wrote an explicit empty string entry, clearing produces the same runtime default but does not preserve the explicit empty entry.
4. **Crash/kill behavior**: after `kill -9` or an unexpected daemon crash, the override may remain in place until the daemon restarts, `restore` is run, or the module is uninstalled. Once the daemon restarts, it detects prior modifications from persisted status and the recorded original state, so a later stop/disable restores the original state.
5. **Platform dependence**: `cmd phone cc`, `cmd activity isfrozen`, logcat event formats, and `dumpsys` output formats vary across Android versions and ROMs. Missing or changed commands can cause startup or apply failures.
6. **Not an anonymity tool**: other apps may identify region from IP address, network/Wi-Fi information, location services, locale, accounts, or other APIs. The module cannot guarantee that an app treats the device as another region.
7. **Limited test coverage**: validation is limited to the environment described under Compatibility; no claim is made for all devices, ROMs, or apps.

## Disclaimer

This project is provided for personal Android system customization and educational purposes.
It overrides the SIM country ISO value reported by the specified Android API. It does not modify the SIM card, carrier subscription, or actual mobile network registration information.
The module does not guarantee that applications will recognize a different region or that other methods of regional identification will be affected.
Users are responsible for ensuring that their use of this software complies with applicable laws, service terms, and organizational policies.
The software is provided 'AS IS', without warranties of any kind.

## License

This project is licensed under the **GNU General Public License v3.0 (GPL-3.0)**. The complete, unmodified license text is in the root [`LICENSE`](LICENSE) file (also included in release ZIPs).

- GPL-3.0 allows use, modification, and redistribution, including commercial use, provided the terms of GPL-3.0 are met (including source-code availability, license text, and copyright/license notices for redistributed copies or derivative works).
- No non-commercial restriction or other additional restriction inconsistent with GPL-3.0 is imposed.
- The module's own source code and build script are in this repository; each release ZIP includes `LICENSE` and `README.md`. There are no bundled third-party libraries or copied upstream source files in this repository.

## Acknowledgements

- KernelSU for the module framework and WebUI integration.
- The Android Open Source Project for Android telephony, CarrierConfig, `cmd phone cc`, and the system shell utilities used by this module.
- No third-party code, libraries, fonts, or assets are bundled in this module.