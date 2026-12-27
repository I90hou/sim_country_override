# SIM Country ISO Override v2.0.3

First public English-only release. This release prepares the project for a professional, privacy-conscious, and auditable public GitHub repository, and includes two code fixes plus a WebUI startup improvement.

## Changes

- Renamed the user-facing project name to **SIM Country ISO Override** (module ID remains `sim_country_override` for upgrade compatibility).
- Translated README, WebUI, shell comments, CLI/status/log messages, configuration comments, module metadata, build script, and documentation into English.
- Rewrote README with project overview, features, actual mechanism, explicit non-goals, requirements, installation, configuration, usage, disable/uninstallation, privacy, compatibility, limitations, disclaimer, license, and acknowledgements.
- Added English CONTRIBUTING.md, SECURITY.md, issue template, and pull request template.
- Updated version metadata to v2.0.3 / versionCode 203 and rebuilt the release ZIP with `LICENSE` and `README.md`.
- No network functionality, telemetry, analytics, permissions, or Android app were added.

## Fixes and Improvements

- **Baseline restoration across daemon restarts/reboots**: the daemon now restores its modified/ownership state from persisted status and by comparing current CarrierConfig override values with the recorded original state at startup. This keeps `disable`/`stop`/exit restoration working when a persistent override already equals the desired value after a restart. Daemon cleanup now restores all slots with a recorded baseline, and the CLI waits longer for multi-slot restoration before falling back to forced termination.
- **Stale PID safety**: daemon startup now verifies `/proc/<pid>/cmdline` contains `sim_countryd` before terminating an old PID from `daemon.pid`, avoiding accidental termination of an unrelated process if a PID is reused.
- **Faster WebUI configuration loading**: added a lightweight `config-json` CLI command that reads only `config.conf`. The WebUI fills the configuration form from this command immediately on page load, then refreshes live status and logs asynchronously instead of blocking configuration inputs on slow system status queries.

## License

GNU General Public License v3.0 (GPL-3.0). See `LICENSE` in the repository and release ZIP.

## Verification Notes

- Shell syntax checks (`bash -n`) and WebUI JavaScript syntax check (`node --check`) passed.
- Repository-wide English-only checks passed for tracked public files, and the release ZIP was rebuilt and checked.
- `sh bin/sim_country.sh config-json` output parsed as valid JSON locally and on the test device.
- Daemon apply, forced kill (`kill -9`) and restart, baseline detection without status, restore-on-stop, and stale-PID safety were tested in an isolated fake-command environment on the test device without touching real CarrierConfig data.
- A read-only `cmd phone cc get-value -s 1 sim_country_iso_override_string` check on the test device returned `STRING ""` with exit code 0.
- Not performed: full real-telephony end-to-end `getSimCountryIso()` verification in a third-party app, or automated WebView click testing inside KernelSU Manager.
