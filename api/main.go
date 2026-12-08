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

	"chat-api/internal/api"
	"chat-api/internal/config"
	"chat-api/internal/events"
	"chat-api/internal/store"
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
	log := newLogger(cfg.LogLevel)

	// ctx is cancelled on SIGTERM (ECS stop) or SIGINT (Ctrl-C).
	ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGINT, syscall.SIGTERM)
	defer stop()

	cluster, err := store.NewCluster(ctx, cfg, log)
	if err != nil {
		return err
	}
	defer cluster.Close()
	go cluster.RunHealthChecks(ctx, cfg.HealthInterval)

	var pub events.Publisher = events.Noop{}
	if cfg.RedisAddr != "" {
		pub = events.NewRedis(cfg.RedisAddr)
	}
	defer pub.Close()

	srv := api.NewServer(store.New(cluster), cluster, pub, log)
	httpSrv := &http.Server{
		Addr:              ":" + cfg.Port,
		Handler:           srv.Routes(),
		ReadHeaderTimeout: 5 * time.Second,
		ReadTimeout:       10 * time.Second,
		WriteTimeout:      15 * time.Second,
		IdleTimeout:       75 * time.Second, // must be > ALB idle timeout (60s) or the ALB sees random 502s
	}

	errCh := make(chan error, 1)
	go func() {
		log.Info("chat-api listening", "port", cfg.Port, "db_nodes", len(cfg.DBNodes))
		errCh <- httpSrv.ListenAndServe()
	}()

	select {
	case err := <-errCh:
		return err
	case <-ctx.Done():
	}

	// Graceful shutdown: fail /healthz first so the load balancer stops routing here,
	// then let in-flight requests finish.
	log.Info("shutting down")
	srv.StartDraining()
	shutdownCtx, cancel := context.WithTimeout(context.Background(), cfg.ShutdownTimeout)
	defer cancel()
	if err := httpSrv.Shutdown(shutdownCtx); err != nil && !errors.Is(err, http.ErrServerClosed) {
		return err
	}
	return nil
}

// newLogger writes JSON to stdout; on ECS the awslogs driver ships it to CloudWatch.
func newLogger(level string) *slog.Logger {
	var l slog.Level
	_ = l.UnmarshalText([]byte(level))
	log := slog.New(slog.NewJSONHandler(os.Stdout, &slog.HandlerOptions{Level: l}))
	slog.SetDefault(log)
	return log
}
