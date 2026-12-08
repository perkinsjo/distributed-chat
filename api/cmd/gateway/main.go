// The realtime gateway: GET /ws, fed by the events the API publishes to Redis.
package main

import (
	"context"
	"errors"
	"log/slog"
	"net/http"
	"os"
	"os/signal"
	"syscall"
	"time"

	"chat-api/internal/config"
	"chat-api/internal/events"
	"chat-api/internal/gateway"
	"chat-api/internal/store"

	"github.com/redis/go-redis/v9"
)

func main() {
	if err := run(); err != nil {
		slog.Error("fatal", "err", err)
		os.Exit(1)
	}
}

func run() error {
	cfg, err := config.Load()
	if err != nil {
		return err
	}
	if cfg.RedisAddr == "" {
		return errors.New("REDIS_ADDR is required for the gateway")
	}
	log := slog.New(slog.NewJSONHandler(os.Stdout, nil))

	ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGINT, syscall.SIGTERM)
	defer stop()

	cluster, err := store.NewCluster(ctx, cfg, log)
	if err != nil {
		return err
	}
	defer cluster.Close()
	go cluster.RunHealthChecks(ctx, cfg.HealthInterval)

	hub := gateway.NewHub(store.New(cluster), log)

	rdb := redis.NewClient(&redis.Options{Addr: cfg.RedisAddr})
	defer rdb.Close()
	sub := rdb.Subscribe(ctx, events.Channel) // reconnects and resubscribes on its own
	defer sub.Close()
	go func() {
		for msg := range sub.Channel() {
			hub.Dispatch(ctx, []byte(msg.Payload))
		}
	}()

	mux := http.NewServeMux()
	mux.HandleFunc("GET /ws", hub.ServeWS)
	mux.HandleFunc("GET /healthz", func(w http.ResponseWriter, r *http.Request) {
		pctx, cancel := context.WithTimeout(r.Context(), time.Second)
		defer cancel()
		if rdb.Ping(pctx).Err() != nil || !cluster.AnyHealthy() {
			w.WriteHeader(http.StatusServiceUnavailable)
		}
	})

	srv := &http.Server{Addr: ":" + cfg.Port, Handler: mux, ReadHeaderTimeout: 5 * time.Second}
	errCh := make(chan error, 1)
	go func() { errCh <- srv.ListenAndServe() }()
	log.Info("gateway listening", "port", cfg.Port)
	select {
	case err := <-errCh:
		return err
	case <-ctx.Done():
		return srv.Close() // open sockets end with the process; clients reconnect
	}
}
