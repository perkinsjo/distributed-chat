# ---- build stage ----
FROM golang:1.25-alpine AS build
WORKDIR /src

# Download deps first so this layer is cached when only source changes.
COPY go.mod go.sum ./
RUN go mod download

COPY . .
# Which program to build: the API (default), or ./cmd/gateway.
ARG CMD=.
# Static binary: no libc needed in the runtime image.
RUN CGO_ENABLED=0 GOOS=linux go build -trimpath -ldflags="-s -w" -o /out/chat-api ${CMD}

# ---- runtime stage ----
# distroless/static: ~2 MB, no shell, runs as non-root. ECS/ALB do the health checking.
FROM gcr.io/distroless/static-debian12:nonroot
COPY --from=build /out/chat-api /chat-api
EXPOSE 8080
USER nonroot:nonroot
ENTRYPOINT ["/chat-api"]