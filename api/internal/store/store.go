package store

import (
	"context"
	"errors"
	"fmt"
	"strconv"
	"strings"
	"time"

	"github.com/google/uuid"
	"github.com/jackc/pgx/v5"
)

var (
	ErrNotFound         = errors.New("room not found")                        // -> 404 room_not_found
	ErrConflict         = errors.New("id conflict")                           // -> 409 id_conflict
	ErrSyncTokenExpired = errors.New("sync token is from another db replica") // -> 410 sync_token_expired
	ErrMessageNotFound  = errors.New("message not found")                     // -> 404 message_not_found
)

type Room struct {
	ID        uuid.UUID `json:"id"`
	Name      string    `json:"name"`
	CreatedBy string    `json:"created_by"`
	CreatedAt time.Time `json:"created_at"`
}

type RoomStats struct {
	Room            Room     `json:"room"`
	MessageCount    int64    `json:"message_count"`
	SubscriberCount int64    `json:"subscriber_count"`
	LastMessage     *Message `json:"last_message"` // null for an empty room
}

type Message struct {
	ID        uuid.UUID `json:"id"`
	RoomID    uuid.UUID `json:"room_id"`
	Sender    string    `json:"sender"`
	Body      string    `json:"body"`
	CreatedAt time.Time `json:"created_at"`
}

type InboxEntry struct {
	Room        Room     `json:"room"`
	LastMessage *Message `json:"last_message"` // null = no messages yet
}

type Mention struct {
	Room    Room    `json:"room"`
	Message Message `json:"message"`
}

type Page struct {
	Limit  int
	Before *uuid.UUID
	After  *uuid.UUID // messages only
	Since  *SyncToken // messages only: arrival-order catch-up (see ListChanges)
	Q      string     // search text (rooms: name, messages: body); "" = no filter
}

type SyncToken struct {
	Node int16
	Seq  int64
}

func (t SyncToken) String() string { return fmt.Sprintf("v1.%d.%d", t.Node, t.Seq) }

func ParseSyncToken(s string) (SyncToken, error) {
	bad := fmt.Errorf("malformed sync token %q", s)
	parts := strings.Split(s, ".")
	if len(parts) != 3 || parts[0] != "v1" {
		return SyncToken{}, bad
	}
	node, err1 := strconv.ParseInt(parts[1], 10, 16)
	seq, err2 := strconv.ParseInt(parts[2], 10, 64)
	t := SyncToken{Node: int16(node), Seq: seq}
	if err1 != nil || err2 != nil || t.Node <= 0 || t.Seq < 0 || t.String() != s {
		return SyncToken{}, bad // String() check rejects "+1", "01", etc.
	}
	return t, nil
}

type Store struct {
	cluster *Cluster
}

func New(c *Cluster) *Store { return &Store{cluster: c} }

func Now() time.Time { return time.Now().UTC().Truncate(time.Microsecond) }

const originNode = `(SELECT node_id FROM node_info)`

func (s *Store) inTx(ctx context.Context, fn func(ctx context.Context, tx pgx.Tx) error) error {
	return s.cluster.Do(ctx, func(ctx context.Context, n *Node) error {
		return pgx.BeginFunc(ctx, n.Pool, func(tx pgx.Tx) error {
			return fn(ctx, tx)
		})
	})
}

func (s *Store) query(ctx context.Context, fn func(ctx context.Context, q querier) error) error {
	return s.queryNode(ctx, func(ctx context.Context, q querier, _ int16) error { return fn(ctx, q) })
}

func (s *Store) queryNode(ctx context.Context, fn func(ctx context.Context, q querier, node int16) error) error {
	return s.cluster.Do(ctx, func(ctx context.Context, n *Node) error {
		return fn(ctx, n.Pool, n.ID)
	})
}

type querier interface {
	QueryRow(ctx context.Context, sql string, args ...any) pgx.Row
	Query(ctx context.Context, sql string, args ...any) (pgx.Rows, error)
}

func roomExists(ctx context.Context, q querier, id uuid.UUID) error {
	var one int
	err := q.QueryRow(ctx, `SELECT 1 FROM rooms WHERE id = $1`, id).Scan(&one)
	if errors.Is(err, pgx.ErrNoRows) {
		return ErrNotFound
	}
	return err
}

func trimPage[T any](rows []T, limit int) ([]T, bool) {
	if len(rows) > limit {
		return rows[:limit], true
	}
	return rows, false
}

// likePattern turns search text into an ILIKE "contains" pattern. A typed % or _ is
// escaped, so it matches itself instead of acting as a wildcard.
func likePattern(q string) string {
	if q == "" {
		return ""
	}
	return "%" + strings.NewReplacer(`\`, `\\`, `%`, `\%`, `_`, `\_`).Replace(q) + "%"
}
