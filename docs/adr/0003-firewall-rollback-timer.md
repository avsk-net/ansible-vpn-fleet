# 0003 - Dead-man's-switch for firewall changes
**Status:** accepted

## Context
Changing default-deny rules over SSH can lock the operator out of a remote host. On bare metal
that means a datacentre visit or a remote-hands ticket.

## Decision
Before loading new rules the role snapshots the current table and arms a transient systemd timer
(`nft-rollback`) that restores it after N seconds. The role then proves it can still reach the
host (`wait_for_connection`) and disarms the timer. If the check fails the play aborts and the
timer rolls the firewall back without human action.

The role only manages `table inet filter`; it never runs `flush ruleset`, which would delete
rules owned by other tools (found the hard way: it wiped Docker's embedded-DNS NAT rules in the lab).

## Consequences
Adds ~2 tasks and a transient unit. Worth it: it turns the classic lockout into a self-healing event.
