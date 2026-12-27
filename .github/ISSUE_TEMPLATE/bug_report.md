---
name: Bug report
about: Report a reproducible problem with SIM Country ISO Override
title: "[Bug] "
labels: bug
assignees: ""
---

## Describe the problem

A clear and concise description of what happened and what you expected.

## Environment

- Android version:
- ROM / build:
- KernelSU version (or other root solution):
- Module version:
- Device model (optional; do not include serial numbers):

## Configuration

Relevant `config.conf` values (remove any personal package names if you prefer):

```sh
TARGET_PACKAGES=""
SIM_SLOTS=""
ACTIVE_CODE=""
INACTIVE_CODE=""
RECHECK_SEC=
```

## Steps to reproduce

1.
2.
3.

## Logs

Paste only relevant lines from `/data/adb/sim_country_override/daemon.log` and `sh /data/adb/modules/sim_country_override/bin/sim_country.sh status`. Remove package names or timestamps you consider private. Do not include IMSI, ICCID, IMEI, phone numbers, or device serial numbers.

## Other context

Add anything else that may help reproduce or understand the issue.
