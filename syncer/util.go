// helper functions for handling common sync actions
package main

import (
	"context"
	"errors"
	"fmt"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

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
