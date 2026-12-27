# Contributing

Contributions are welcome. Please keep changes narrowly scoped to the module's purpose: overriding the SIM country ISO value reported through Android's `sim_country_iso_override_string` CarrierConfig override for selected SIM slots.

## Guidelines

- Use English for all public-facing text, comments, documentation, issue reports, and commit messages.
- Do not add telemetry, analytics, network requests, Android apps, or unrelated permissions/features.
- Do not modify SIM card contents, IMSI, ICCID, IMEI, phone numbers, MCC/MNC, APN settings, or network registration behavior.
- Preserve the existing safe configuration parsing: never `source` or execute user-editable configuration files.
- Keep original-state recording and restoration behavior intact, and document any known limitation.
- Test shell syntax locally (`sh -n` or `bash -n`) and check WebUI JavaScript syntax when changing UI files.
- If you test on a real device, describe the Android version, ROM, KernelSU version, and exact steps in the pull request. Do not include personal identifiers, SIM identifiers, device serial numbers, or private logs.

## Development

```sh
./build.sh                  # build dist/sim_country_override-v2.0.3.zip
sh bin/sim_country.sh version
```

There is no compilation step; the module is shell scripts plus an inline HTML/JavaScript WebUI. Host packaging requires `sh` and `zip`; optional ADB deployment uses `ADB_DEVICE=<serial> ./build.sh install`.

## License

By contributing, you agree that your contributions are licensed under the GNU General Public License v3.0 (GPL-3.0), the same license as this project.
