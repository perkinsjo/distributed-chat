.PHONY: run test vet up down logs smoke drills failover compare

# Run the API on your machine against the compose databases (ports 5441-5443).
# Stop the api container first (docker compose stop api), or set PORT to something else.
run:
	DB_NODES="1=postgres://user:password@localhost:5441/chatdb?sslmode=disable,2=postgres://user:password@localhost:5442/chatdb?sslmode=disable,3=postgres://user:password@localhost:5443/chatdb?sslmode=disable" \
	go run .

test:
	go test ./...

vet:
	gofmt -l . && go vet ./...

up:
	docker compose up -d --build

down:
	docker compose down -v

logs:
	docker compose logs -f api

smoke:
	./scripts/smoke.sh

drills:
	./scripts/drills.sh

# Stop db3 (alice's home node) and show the API keeps serving from another node.
# sync3 shares db3's network namespace, so it is restarted once db3 is back.
failover:
	docker compose stop db3
	sleep 3
	curl -s localhost:8080/healthz; echo
	curl -s -X POST -H 'X-User-ID: alice' -H 'Content-Type: application/json' -d '{"name":"during-outage"}' localhost:8080/rooms; echo
	docker compose start db3
	docker compose restart sync3

# Joseph's convergence check: row counts and content hash per node.
compare:
	bash ../scripts/compare.sh
