// Functions for syncing messages, rooms, and subscriptions
package main

import (
	"context"
	"errors"
	"fmt"
	"log"
	"time"
	"uuid"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

// Longest a read from a peer may take, including connecting. Without it, a read on a
// connection that was cut off mid-partition hangs long after the network is back.
// Must be longer than connect_timeout, and long enough to pull a full backlog.
const pullTimeout = 10 * time.Second

type Message struct {
	ID         uuid.UUID `db:"id"`
	RoomID     uuid.UUID `db:"room_id"`
	Sender     string    `db:"sender"`
	Body       string    `db:"body"`
	CreatedAt  time.Time `db:"created_at"`
	OriginNode int16     `db:"origin_node"`
	ChangedSeq int64     `db:"changed_seq"`
}

type Room struct {
	ID         uuid.UUID `db:"id"`
	Name       string    `db:"name"`
	CreatedBy  string    `db:"created_by"`
	CreatedAt  time.Time `db:"created_at"`
	OriginNode int16     `db:"origin_node"`
	ChangedSeq int64     `db:"changed_seq"`
}

type Subscription struct {
	RoomID     uuid.UUID `db:"room_id"`
	UserID     string    `db:"user_id"`
	Subscribed bool      `db:"subscribed"`
	Version    int64     `db:"version"`
	OriginNode int16     `db:"origin_node"`
	ChangedSeq int64     `db:"changed_seq"`
}

// These functions all do pretty much the same thing
// 1. Read latest version
// 2. Request Peer for all items new than version
// 3. Merge Peer data with local DB. On Conflict, take item from lowest node ID (messages/rooms), or last write (subscriptions)
// 4. Update sync table to reflect new latest version

func syncMessges(ctx context.Context, localPool *pgxpool.Pool, node int16, pool *pgxpool.Pool) {
	lastSeq, err := readBookmark(ctx, localPool, node, "last_seq_messages")
	if err != nil {
		fmt.Printf("Error reading sync_state: %s\n", err.Error())
		return
	}

	pullCtx, cancel := context.WithTimeout(ctx, pullTimeout)
	defer cancel()
	rows, err := pool.Query(pullCtx, "SELECT id, room_id, sender, body, created_at, origin_node, changed_seq FROM messages WHERE changed_seq > $1", lastSeq)
	if err != nil {
		fmt.Printf("Error reading node %d: %s\n", node, err.Error())
		return
	}
	defer rows.Close()
	pulled, err := pgx.CollectRows(rows, pgx.RowToStructByName[Message])
	if err != nil {
		fmt.Printf("Error scanning node %d results: %s\n", node, err.Error())
		return
	}

	batch := &pgx.Batch{}
	var maxChangeSeq int64 = lastSeq
	for _, r := range pulled {
		maxChangeSeq = max(maxChangeSeq, r.ChangedSeq)
		batch.Queue(`INSERT INTO messages (id, room_id, sender, body, created_at, origin_node) 
							 VALUES ($1, $2, $3, $4, $5, $6) 
							 ON CONFLICT (id) DO UPDATE
							 SET room_id = EXCLUDED.room_id, sender = EXCLUDED.sender, body = EXCLUDED.body,
    						 	 created_at = EXCLUDED.created_at, origin_node = EXCLUDED.origin_node
							 WHERE EXCLUDED.origin_node < messages.origin_node
							 RETURNING id, (xmax <> 0) AS overwritten`,
			r.ID, r.RoomID, r.Sender, r.Body, r.CreatedAt, r.OriginNode)
	}
	if err := rows.Err(); err != nil {
		return
	}

	var lag lagStats
	err = runTransaction(ctx, localPool, "last_seq_messages", node, maxChangeSeq, func(tx pgx.Tx) error {
		results := tx.SendBatch(ctx, batch)
		for _, r := range pulled {
			var id uuid.UUID
			var overwritten bool
			err := results.QueryRow().Scan(&id, &overwritten)
			if errors.Is(err, pgx.ErrNoRows) {
				continue
			}
			if err != nil {
				results.Close()
				return err
			}
			if overwritten {
				log.Printf("ID collision: message %s replaced by node %d's version\n", id, r.OriginNode)
			} else {
				lag.add(r.CreatedAt)
			}
		}
		if err := results.Close(); err != nil {
			return err
		}
		return nil
	})
	if err != nil {
		fmt.Printf("Error performing transaction: %s\n", err.Error())
	} else {
		lag.log("messages", node)
	}

}

func syncRooms(ctx context.Context, localPool *pgxpool.Pool, node int16, pool *pgxpool.Pool) {
	lastSeq, err := readBookmark(ctx, localPool, node, "last_seq_rooms")
	if err != nil {
		fmt.Printf("Error reading sync_state: %s\n", err.Error())
		return
	}

	pullCtx, cancel := context.WithTimeout(ctx, pullTimeout)
	defer cancel()
	rows, err := pool.Query(pullCtx, "SELECT id, name, created_by, created_at, origin_node, changed_seq FROM rooms WHERE changed_seq > $1", lastSeq)
	if err != nil {
		fmt.Printf("Error reading node %d: %s\n", node, err.Error())
		return
	}
	defer rows.Close()
	pulled, err := pgx.CollectRows(rows, pgx.RowToStructByName[Room])
	if err != nil {
		fmt.Printf("Error scanning node %d results: %s\n", node, err.Error())
		return
	}

	batch := &pgx.Batch{}
	var maxChangeSeq int64 = lastSeq
	for _, r := range pulled {
		maxChangeSeq = max(maxChangeSeq, r.ChangedSeq)
		batch.Queue(`INSERT INTO rooms (id, name, created_by, created_at, origin_node) 
							 VALUES ($1, $2, $3, $4, $5) 
							 ON CONFLICT (id) DO UPDATE
							 SET name = EXCLUDED.name, created_by = EXCLUDED.created_by,
    						 	 created_at = EXCLUDED.created_at, origin_node = EXCLUDED.origin_node
							 WHERE EXCLUDED.origin_node < rooms.origin_node
							 RETURNING id, (xmax <> 0) AS overwritten`,
			r.ID, r.Name, r.CreatedBy, r.CreatedAt, r.OriginNode)
	}
	if err := rows.Err(); err != nil {
		return
	}

	var lag lagStats
	err = runTransaction(ctx, localPool, "last_seq_rooms", node, maxChangeSeq, func(tx pgx.Tx) error {
		results := tx.SendBatch(ctx, batch)
		for _, r := range pulled {
			var id uuid.UUID
			var overwritten bool
			err := results.QueryRow().Scan(&id, &overwritten)
			if errors.Is(err, pgx.ErrNoRows) {
				continue
			}
			if err != nil {
				results.Close()
				return err
			}
			if overwritten {
				log.Printf("ID collision: room %s replaced by node %d's version\n", id, r.OriginNode)
			} else {
				lag.add(r.CreatedAt)
			}
		}
		if err := results.Close(); err != nil {
			return err
		}
		return nil
	})

	if err != nil {
		fmt.Printf("Error performing transaction: %s\n", err.Error())
	} else {
		lag.log("rooms", node)
	}
}

func syncSubscriptions(ctx context.Context, localPool *pgxpool.Pool, node int16, pool *pgxpool.Pool) {
	lastSeq, err := readBookmark(ctx, localPool, node, "last_seq_subscriptions")
	if err != nil {
		fmt.Printf("Error reading sync_state: %s\n", err.Error())
		return
	}

	pullCtx, cancel := context.WithTimeout(ctx, pullTimeout)
	defer cancel()
	rows, err := pool.Query(pullCtx, "SELECT room_id, user_id, subscribed, version, origin_node, changed_seq FROM subscriptions WHERE changed_seq > $1", lastSeq)
	if err != nil {
		fmt.Printf("Error reading node %d: %s\n", node, err.Error())
		return
	}
	defer rows.Close()
	pulled, err := pgx.CollectRows(rows, pgx.RowToStructByName[Subscription])
	if err != nil {
		fmt.Printf("Error scanning node %d results: %s\n", node, err.Error())
		return
	}

	batch := &pgx.Batch{}
	var maxChangeSeq int64 = lastSeq
	for _, r := range pulled {
		maxChangeSeq = max(maxChangeSeq, r.ChangedSeq)
		batch.Queue(`INSERT INTO subscriptions (room_id, user_id, subscribed, version, origin_node)
					 VALUES ($1, $2, $3, $4, $5)
					 ON CONFLICT (room_id, user_id) DO UPDATE
					 SET subscribed = EXCLUDED.subscribed, version = EXCLUDED.version,
    				 	origin_node = EXCLUDED.origin_node
					 WHERE (EXCLUDED.version, EXCLUDED.origin_node) 
					 	> (subscriptions.version, subscriptions.origin_node)`,
			r.RoomID, r.UserID, r.Subscribed, r.Version, r.OriginNode)
	}
	if err := rows.Err(); err != nil {
		return
	}
	err = runTransaction(ctx, localPool, "last_seq_subscriptions", node, maxChangeSeq, func(tx pgx.Tx) error {
		results := tx.SendBatch(ctx, batch)
		return results.Close()
	})
	if err != nil {
		fmt.Printf("Error performing transaction: %s\n", err.Error())
	}
}
