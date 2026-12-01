.PHONY: run test vet up down logs smoke failover

# Run the API on your machine against the compose databases (ports 5433-5435).
run:
	DB_NODES="1=postgres://chat:chat@localhost:5433/chat?sslmode=disable,2=postgres://chat:chat@localhost:5434/chat?sslmode=disable,3=postgres://chat:chat@localhost:5435/chat?sslmode=disable" \
	DB_PREFERRED_NODE=1 go run .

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

# Stop the preferred DB node and show the API keeps serving from another node.
failover:
	docker compose stop db1
	sleep 3
	curl -s localhost:8080/healthz; echo
	curl -s -X POST -H 'X-User-ID: alice' -H 'Content-Type: application/json' -d '{"name":"during-outage"}' localhost:8080/rooms; echo
	docker compose start db1
