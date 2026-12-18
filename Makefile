# One-command lab: `make up` builds the fleet and converges it. `make destroy` removes everything.
SHELL := /bin/bash
FLEET_SIZE ?= 6
export FLEET_SIZE
AP := ansible-playbook

.PHONY: help up init fleet deploy check idempotence test lint molecule status destroy clean
help:        ## Show targets
	@grep -E '^[a-z-]+:.*##' $(MAKEFILE_LIST) | awk -F':.*## ' '{printf "  %-12s %s\n", $$1, $$2}'

up: init fleet deploy        ## Create secrets + fleet and converge it (one command)
init:        ## Generate vault password, vault file and demo WireGuard peers (never committed)
	scripts/init.sh
fleet:       ## Start the lab fleet (FLEET_SIZE=6, max 20)
	scripts/fleet.sh up
deploy:      ## Rolling deploy: canaries first, then batches with health gates
	$(AP) playbooks/site.yml
check:       ## Dry run with a diff, changes nothing
	$(AP) playbooks/site.yml --check --diff
idempotence: ## Prove a second run changes nothing (fails if there are no hosts or any change)
	@$(AP) playbooks/site.yml > .lab/idempotence.log 2>&1 || { tail -n 30 .lab/idempotence.log; echo "RUN FAILED"; exit 1; }
	@grep -E '^vpn-.*: ok=' .lab/idempotence.log
	@n=$$(grep -cE '^vpn-.*: ok=' .lab/idempotence.log); [ "$$n" -ge 1 ] || { echo "NO HOSTS: nothing was tested"; exit 1; }; \
	if grep -E '^vpn-.*changed=[1-9]' .lab/idempotence.log; then echo "NOT IDEMPOTENT"; exit 1; else echo "idempotent: changed=0 on all $$n hosts"; fi
test:        ## Unit tests + dependency-free checks
	python -m pytest -q tests
lint:        ## yamllint + ansible-lint
	yamllint . && ansible-lint
molecule:    ## Per-role Molecule tests (converge, idempotence, verify)
	@for r in base wireguard node_exporter; do (cd roles/$$r && molecule test) || exit 1; done
status:      ## Show fleet state
	scripts/fleet.sh status
destroy:     ## Tear down the fleet
	scripts/fleet.sh down
clean: destroy ## Also remove lab keys and generated secrets
	rm -rf .lab inventory/group_vars/vpn_nodes/vault.yml inventory/group_vars/vpn_nodes/peers.yml
