# Security Policy

This module runs as root inside KernelSU and changes a CarrierConfig override using Android system commands. Treat it as privileged local system software.

## Reporting

- Do not include device serial numbers, SIM identifiers, phone numbers, private network details, or other sensitive logs in public issues.
- If GitHub private vulnerability reporting is available for this repository, use it for security-sensitive reports. Otherwise, open a minimal public issue describing the affected file/function without including sensitive data.

## Scope Reminders

- Configuration files are parsed line by line with a whitelist; user-editable configuration must never be `source`d or executed.
- The module must not add network communication, telemetry, Android apps, or permissions.
- The module must not modify SIM identity data, MCC/MNC, IMSI, ICCID, IMEI, phone numbers, APN settings, or network registration.
- `clear-values` removes all CarrierConfig overrides for a SIM slot; use with care.
