.PHONY: up test down all lint

up:      ## Create the kind cluster, install Capsule and the tenants
	scripts/up.sh

test:    ## Run every isolation check (installs the vclusters too)
	tests/run-all.sh

all: up test

down:    ## Delete the kind cluster
	scripts/down.sh

lint:    ## Shellcheck the scripts
	shellcheck -x scripts/*.sh tests/*.sh
