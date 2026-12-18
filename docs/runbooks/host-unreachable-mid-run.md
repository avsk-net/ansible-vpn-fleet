# Runbook: host unreachable during a rollout
**Symptom:** `UNREACHABLE` for one host in the play recap, rollout continues or aborts.

1. Check `max_fail_percentage`: if breached the play already stopped. Nothing else changed.
2. `scripts/fleet.sh status` (lab) or ping/SSH the host (prod).
3. If it was a firewall change, wait `base_firewall_rollback_seconds` (60 s): the timer restores the previous ruleset.
4. Re-run for just that host: `ansible-playbook playbooks/site.yml --limit <host>`.
5. If it still fails, remove it from `canary`/`rest` (stop labelling it) and open an incident; do not force it.
