.PHONY: tutorial verify down lint

tutorial: ## Run every command in tutorial/ in order (creates the cluster)
	scripts/run-tutorial.sh

verify:   ## Check the end state after the tutorial
	tests/verify.sh

down:     ## Delete the cluster, Keycloak, OpenLDAP and the tutorial's users
	scripts/down.sh

lint:     ## Shellcheck the scripts
	shellcheck -x scripts/*.sh tests/*.sh
