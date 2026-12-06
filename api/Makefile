# Go commands for the API. The stack (up, down, smoke, drills, ...) is in the root Makefile;
# those names work from here too.
.PHONY: run test vet up up-api down ps logs smoke drills compare failover

# Run the API on your machine against the compose databases (ports 5441-5443).
# Takes over port 8080 from the api container; `make up-api` gives it back.
run:
	docker compose stop api
	DB_NODES="1=postgres://user:password@localhost:5441/chatdb?sslmode=disable,2=postgres://user:password@localhost:5442/chatdb?sslmode=disable,3=postgres://user:password@localhost:5443/chatdb?sslmode=disable" \
	go run .

test:
	go test ./...

vet:
	@out=$$(gofmt -l .); [ -z "$$out" ] || { echo "Run gofmt -w on:"; echo "$$out"; exit 1; }
	go vet ./...

up up-api down ps logs smoke drills compare failover:
	@$(MAKE) --no-print-directory -C .. $@
