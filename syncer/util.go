// helper functions for handling common sync actions
package main

import (
	"context"
	"errors"
	"fmt"
	"os"
	"strconv"
	"strings"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

func loadConfig() (Config, error) {
	var cfg Config
	var missing []string
	get := func(name string) string {
		v := strings.TrimSpace(os.Getenv(name))
		if v == "" {
			missing = append(missing, name)
		}
		return v
	}

	nodeID := get("NODE_ID")
	cfg.DBUser = get("DB_USER")
	cfg.DBPassword = get("DB_PASSWORD")
	cfg.DBName = get("DB_NAME")
	peers := get("PEERS")
	if len(missing) > 0 {
		return Config{}, fmt.Errorf("missing environment variables: %s", strings.Join(missing, ", "))
	}

	id, err := strconv.ParseInt(nodeID, 10, 16)
	if err != nil || id < 1 {
		return Config{}, fmt.Errorf("NODE_ID %q: must be a positive integer", nodeID)
	}
	cfg.NodeID = int16(id)

	cfg.Peers = make(map[int16]string)
	for _, entry := range strings.Split(peers, ",") {
		idStr, addr, ok := strings.Cut(strings.TrimSpace(entry), ":")
		peerID, err := strconv.ParseInt(strings.TrimSpace(idStr), 10, 16)
		if !ok || err != nil || peerID < 1 || strings.TrimSpace(addr) == "" {
			return Config{}, fmt.Errorf("PEERS entry %q: expected id:address", entry)
		}
		if int16(peerID) == cfg.NodeID {
			return Config{}, fmt.Errorf("PEERS lists this node's own ID %d", peerID)
		}
		if _, dup := cfg.Peers[int16(peerID)]; dup {
			return Config{}, fmt.Errorf("PEERS lists node %d twice", peerID)
		}
		cfg.Peers[int16(peerID)] = strings.TrimSpace(addr)
	}
	return cfg, nil
}

// returns latest version for the given column and node
func readBookmark(ctx context.Context, local *pgxpool.Pool, peer int16, column string) (int64, error) {
	var lastSeq int64
	err := local.QueryRow(ctx,
		fmt.Sprintf("SELECT %s FROM sync_state WHERE peer_node = $1", pgx.Identifier{column}.Sanitize()),
		peer).Scan(&lastSeq)
	if errors.Is(err, pgx.ErrNoRows) {
		lastSeq = 0 // no bookmark yet for this peer
	} else if err != nil {
		return 0, err
	}
	return lastSeq, nil
}

// starts a transaction, executes user callback, updates version, and commits transaction
func runTransaction(ctx context.Context, local *pgxpool.Pool, column string, node int16, maxChangeSeq int64, sendBatch func(pgx.Tx) error) error {
	tx, err := local.Begin(ctx)
	if err != nil {
		return err
	}
	defer tx.Rollback(ctx)

	// ordinarily, there is a trigger for auto-incrementing the version.
	// this flag disables it so the version matches whats on the peer
	if _, err := tx.Exec(ctx, "SET LOCAL app.syncing = 'on'"); err != nil {
		return err
	}

	// this takes care of updating the table containing the data
	err = sendBatch(tx)
	if err != nil {
		return err
	}

	tag, err := tx.Exec(ctx,
		fmt.Sprintf("UPDATE sync_state SET %s = $1, updated_at = now() WHERE peer_node = $2", column),
		maxChangeSeq,
		node)
	if err != nil {
		return err
	}
	if tag.RowsAffected() == 0 {
		_, err := tx.Exec(ctx,
			fmt.Sprintf("INSERT INTO sync_state (peer_node, %s, updated_at) VALUES ($1, $2, now())", column),
			node,
			maxChangeSeq)
		if err != nil {
			return err
		}
	}
	err = tx.Commit(ctx)
	if err != nil {
		return err
	}
	return nil
}
