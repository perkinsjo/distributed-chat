package main

import (
	"context"
	"fmt"
	"os"
	"strconv"
	"strings"

	"github.com/jackc/pgx/v5/pgxpool"
)

func connectLocal(ctx context.Context, cfg Config) (*pgxpool.Pool, error) {
	connString := fmt.Sprintf("postgres://%s:%s@localhost:5432/%s?connect_timeout=5", cfg.DBUser, cfg.DBPassword, cfg.DBName)

	pool, err := pgxpool.New(ctx, connString)
	if err != nil {
		return nil, fmt.Errorf("local db: %w", err)
	}
	if err := pool.Ping(ctx); err != nil {
		pool.Close()
		return nil, fmt.Errorf("local db: %w", err)
	}
	return pool, nil
}

func getPeers() map[int16]string {
	env := os.Getenv("PEERS")
	peers := make(map[int16]string)
	for _, entry := range strings.Split(env, ",") {
		idStr, ip, ok := strings.Cut(entry, ":")
		if !ok {
			continue
		}
		id, err := strconv.ParseInt(strings.TrimSpace(idStr), 10, 16)
		if err != nil {
			continue
		}
		peers[int16(id)] = strings.TrimSpace(ip)
	}
	return peers
}

func connectPeers(ctx context.Context, cfg Config, nodes map[int16]string) (map[int16]*pgxpool.Pool, error) {
	pools := make(map[int16]*pgxpool.Pool)
	for id, ip := range nodes {
		connString := fmt.Sprintf("postgres://%s:%s@%s:5432/%s?connect_timeout=5", cfg.DBUser, cfg.DBPassword, ip, cfg.DBName)

		connCfg, err := pgxpool.ParseConfig(connString)
		if err != nil {
			for _, p := range pools {
				p.Close()
			}
			return nil, fmt.Errorf("peer %s: %w", ip, err)
		}
		connCfg.MaxConns = 2

		pool, err := pgxpool.NewWithConfig(ctx, connCfg)
		if err != nil {
			for _, p := range pools {
				p.Close()
			}
			return nil, fmt.Errorf("peer %s: %w", ip, err)
		}
		pools[id] = pool
	}
	return pools, nil
}
