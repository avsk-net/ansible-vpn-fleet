# Runbook: a config change fails the health gate
**Symptom:** `FAILED` in a `Health gate` or `Post-deploy gate` task.

1. The play stopped for that batch; later batches have not been touched.
2. Read the failing assertion (sshd, nft policy, wg listen-port, metrics 401/200).
3. Fix the variable or template in Git, run `make check` (dry run with diff), then re-run `make deploy`.
4. Canary hosts that already took the change are healthy by definition (they passed the gates). Verify with `make idempotence`.
