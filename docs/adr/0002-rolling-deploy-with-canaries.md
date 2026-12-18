# 0002 - Canary first, then percentage batches
**Status:** accepted

## Context
A bad change to a 150-node VPN fleet takes users offline. Blast radius must be bounded.

## Decision
`site.yml` has two plays. Canaries run `serial: 1` with `max_fail_percentage: 0`, so one failure
stops everything. The rest run with `serial: ["25%", "50%", "100%"]` and `max_fail_percentage: 20`.
Every batch ends with post-deploy gates (sshd config effective, firewall policy drop, WireGuard
listening, metrics authenticated).

## Consequences
A full run is slower than `serial: 100%`, which is the point. At 150 hosts the percentages
scale automatically, and `--limit region_xx` allows a single-region rollout.
