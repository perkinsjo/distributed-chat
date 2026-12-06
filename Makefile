# Local stack: db1-db3, sync1-sync3, the Chat API, Redis, the realtime gateway and the
# frontend. `make` lists the commands.

# api/docker-compose.yml includes the root docker-compose.yml, so it describes everything.
DC := docker compose -f api/docker-compose.yml
N ?= 3
S ?= api
WEB_PORT ?= 3000
export WEB_PORT
HEALTH = localhost:8080/healthz

.DEFAULT_GOAL := help
.PHONY: help up up-api down ps logs wait dev lint test smoke proxy realtime drills compare check \
	sync-stop sync-start db-stop db-start failover

help: ## List the commands
	@awk -F ':.*## ' '/^[a-z-]+:.*## /{printf "  make %-11s %s\n", $$1, $$2} /^##@/{printf "\n%s\n", substr($$0, 5)}' Makefile

##@ Run
up: ## Build and start everything: web on :3000, API on :8080 (WEB_PORT=3001 moves web)
	$(DC) up -d --build
	@$(MAKE) --no-print-directory wait HEALTH=localhost:$(WEB_PORT)/api/healthz
	@echo "Ready: http://localhost:$(WEB_PORT)"

up-api: ## Same, without the frontend
	$(DC) up -d --build api gateway sync1 sync2 sync3
	@$(MAKE) --no-print-directory wait

down: ## Stop everything and wipe the local databases
	$(DC) down -v

ps: ## Show the containers and each database node's health
	@$(DC) ps -a --format 'table {{.Service}}\t{{.Status}}\t{{.Ports}}'
	@curl -s -m 3 localhost:8080/healthz || echo "API not reachable on :8080"; echo

logs: ## Follow one service's logs (S=api, web, sync1, db1, ...)
	$(DC) logs -f --tail 50 $(S)

dev: ## Frontend dev server with hot reload (run `make up-api` first)
	$(DC) stop web
	cd web && { [ -d node_modules ] || npm ci; } && NEXT_PUBLIC_WS_URL=ws://localhost:8081/ws npm run dev -- -p $(WEB_PORT)

# Wait until the API answers and all three database nodes are up. `up` asks through the
# frontend, so it waits for that too.
wait:
	@for i in $$(seq 60); do \
	  curl -s -m 2 $(HEALTH) | grep -q '"1":"up","2":"up","3":"up"' && exit 0; sleep 0.5; \
	done; echo "Not healthy after 30 s. Look at: make ps, make logs"; exit 1

##@ Test
lint: ## gofmt, go vet and ESLint
	@$(MAKE) --no-print-directory -C api vet
	cd web && { [ -d node_modules ] || npm ci; } && npm run lint

test: ## Go unit tests
	@$(MAKE) --no-print-directory -C api test

smoke: ## 63 API checks
	api/scripts/smoke.sh

proxy: ## 30 checks through the frontend
	web/scripts/check-proxy.sh http://localhost:$(WEB_PORT)

realtime: ## 12 checks of the WebSocket gateway
	node api/scripts/realtime.mjs

drills: ## 28 failure checks (stops and restarts containers)
	api/scripts/drills.sh

compare: ## Do all three databases hold the same data?
	@bash scripts/compare.sh

check: ## Start everything, then run every test above
	@for t in lint test up smoke proxy realtime drills compare; do \
	  echo; echo "=== $$t"; $(MAKE) --no-print-directory $$t || { echo "FAILED: $$t"; exit 1; }; \
	done; echo; echo "All checks passed"

##@ Demo
sync-stop: ## Partition: the databases stop syncing, users keep chatting
	$(DC) stop sync1 sync2 sync3

sync-start: ## Heal it: late messages arrive
	$(DC) start sync1 sync2 sync3

db-stop: ## Take down one database (N=3 is alice's)
	$(DC) stop db$(N)

# syncN shares dbN's network, so it has to be restarted after dbN comes back.
db-start: ## Bring it back, with its sync worker
	$(DC) start db$(N)
	$(DC) restart sync$(N)
	@$(MAKE) --no-print-directory wait

failover: ## Stop db3, create a room as alice anyway, bring db3 back
	@$(MAKE) --no-print-directory db-stop N=3
	@sleep 3; curl -s localhost:8080/healthz; echo
	@curl -s -X POST -H 'X-User-ID: alice' -H 'Content-Type: application/json' -d '{"name":"during-outage"}' localhost:8080/rooms; echo
	@$(MAKE) --no-print-directory db-start N=3
