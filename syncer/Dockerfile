# Build context is ./syncer, which contains go.mod, go.sum and the main package.
FROM golang:1.27 AS build
WORKDIR /src
COPY go.mod go.sum ./
RUN go mod download
COPY . .
RUN CGO_ENABLED=0 go build -o /out/syncer .

FROM gcr.io/distroless/static-debian12
COPY --from=build /out/syncer /syncer
ENTRYPOINT ["/syncer"]