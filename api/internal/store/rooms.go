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
	err = s.inTx(ctx, func(ctx context.Context, tx pgx.Tx, node int16) error {
		out, err = scanRoom(tx.QueryRow(ctx, `
			INSERT INTO rooms (id, name, created_by, created_at, origin_node)
			VALUES ($1, $2, $3, $4, $5)
			ON CONFLICT (id) DO NOTHING
			RETURNING `+roomCols,
			in.ID, in.Name, in.CreatedBy, in.CreatedAt, node))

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
		return setSubscription(ctx, tx, node, in.ID, in.CreatedBy, true)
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

func (s *Store) ListRooms(ctx context.Context, user string, subscribedOnly bool, p Page) ([]Room, bool, error) {
	// $1 = before (nullable), $2 = limit+1, $3 = user (only used when subscribedOnly)
	sql := `SELECT r.id, r.name, r.created_by, r.created_at FROM rooms r
	        WHERE ($1::uuid IS NULL OR r.id < $1)
	        ORDER BY r.id DESC LIMIT $2`
	args := []any{p.Before, p.Limit + 1}
	if subscribedOnly {
		sql = `SELECT r.id, r.name, r.created_by, r.created_at FROM rooms r
		       JOIN subscriptions s ON s.room_id = r.id AND s.user_id = $3 AND s.subscribed
		       WHERE ($1::uuid IS NULL OR r.id < $1)
		       ORDER BY r.id DESC LIMIT $2`
		args = append(args, user)
	}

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
