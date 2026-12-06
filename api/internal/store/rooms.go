package store

import (
	"context"
	"errors"

	"github.com/google/uuid"
	"github.com/jackc/pgx/v5"
)

const roomCols = `id, name, created_by, created_at`

func scanRoom(row pgx.Row) (Room, error) {
	var r Room
	err := row.Scan(&r.ID, &r.Name, &r.CreatedBy, &r.CreatedAt)
	return r, err
}

func (s *Store) CreateRoom(ctx context.Context, in Room) (out Room, created bool, err error) {
	err = s.inTx(ctx, func(ctx context.Context, tx pgx.Tx) error {
		out, err = scanRoom(tx.QueryRow(ctx, `
			INSERT INTO rooms (id, name, created_by, created_at, origin_node)
			VALUES ($1, $2, $3, $4, `+originNode+`)
			ON CONFLICT (id) DO NOTHING
			RETURNING `+roomCols,
			in.ID, in.Name, in.CreatedBy, in.CreatedAt))

		if errors.Is(err, pgx.ErrNoRows) { // ID already taken: idempotent retry or conflict?
			created = false
			out, err = scanRoom(tx.QueryRow(ctx, `SELECT `+roomCols+` FROM rooms WHERE id = $1`, in.ID))
			if err != nil {
				return err
			}
			if out.Name != in.Name || out.CreatedBy != in.CreatedBy {
				return ErrConflict
			}
			return nil // replay: do not touch the subscription again
		}
		if err != nil {
			return err
		}
		created = true
		return setSubscription(ctx, tx, in.ID, in.CreatedBy, true)
	})
	return out, created, err
}

func (s *Store) GetRoom(ctx context.Context, id uuid.UUID) (r Room, err error) {
	err = s.query(ctx, func(ctx context.Context, q querier) error {
		r, err = scanRoom(q.QueryRow(ctx, `SELECT `+roomCols+` FROM rooms WHERE id = $1`, id))
		if errors.Is(err, pgx.ErrNoRows) {
			return ErrNotFound
		}
		return err
	})
	return r, err
}

// GetRoomStats reads everything from one node, so the numbers are that node's view.
func (s *Store) GetRoomStats(ctx context.Context, id uuid.UUID) (st RoomStats, err error) {
	err = s.query(ctx, func(ctx context.Context, q querier) error {
		st.Room, err = scanRoom(q.QueryRow(ctx, `SELECT `+roomCols+` FROM rooms WHERE id = $1`, id))
		if errors.Is(err, pgx.ErrNoRows) {
			return ErrNotFound
		}
		if err != nil {
			return err
		}
		err = q.QueryRow(ctx, `SELECT
				(SELECT count(*) FROM messages WHERE room_id = $1),
				(SELECT count(*) FROM subscriptions WHERE room_id = $1 AND subscribed)`,
			id).Scan(&st.MessageCount, &st.SubscriberCount)
		if err != nil {
			return err
		}
		last, err := scanMessage(q.QueryRow(ctx, `SELECT `+messageCols+` FROM messages
			WHERE room_id = $1 ORDER BY id DESC LIMIT 1`, id))
		if errors.Is(err, pgx.ErrNoRows) {
			st.LastMessage = nil
			return nil
		}
		st.LastMessage = &last
		return err
	})
	return st, err
}

func (s *Store) ListRooms(ctx context.Context, user string, subscribedOnly bool, p Page) ([]Room, bool, error) {
	// $1 = before (nullable), $2 = limit+1, $3 = name search ('' = all),
	// $4 = user (only used when subscribedOnly)
	sql := `SELECT r.id, r.name, r.created_by, r.created_at FROM rooms r`
	args := []any{p.Before, p.Limit + 1, likePattern(p.Q)}
	if subscribedOnly {
		sql += ` JOIN subscriptions s ON s.room_id = r.id AND s.user_id = $4 AND s.subscribed`
		args = append(args, user)
	}
	sql += ` WHERE ($1::uuid IS NULL OR r.id < $1) AND ($3::text = '' OR r.name ILIKE $3)
	         ORDER BY r.id DESC LIMIT $2`

	var rooms []Room
	err := s.query(ctx, func(ctx context.Context, q querier) error {
		rows, err := q.Query(ctx, sql, args...)
		if err != nil {
			return err
		}
		rooms, err = pgx.CollectRows(rows, func(r pgx.CollectableRow) (Room, error) { return scanRoom(r) })
		return err
	})
	if err != nil {
		return nil, false, err
	}
	rooms, more := trimPage(rooms, p.Limit)
	return rooms, more, nil
}
