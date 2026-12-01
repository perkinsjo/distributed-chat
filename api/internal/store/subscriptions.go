package store

import (
	"context"

	"github.com/google/uuid"
	"github.com/jackc/pgx/v5"
)

func (s *Store) Subscribe(ctx context.Context, roomID uuid.UUID, user string) error {
	return s.changeSubscription(ctx, roomID, user, true)
}

func (s *Store) Unsubscribe(ctx context.Context, roomID uuid.UUID, user string) error {
	return s.changeSubscription(ctx, roomID, user, false)
}

func (s *Store) changeSubscription(ctx context.Context, roomID uuid.UUID, user string, want bool) error {
	return s.inTx(ctx, func(ctx context.Context, tx pgx.Tx, node int16) error {
		if err := roomExists(ctx, tx, roomID); err != nil {
			return err
		}
		return setSubscription(ctx, tx, node, roomID, user, want)
	})
}

func setSubscription(ctx context.Context, tx pgx.Tx, node int16, roomID uuid.UUID, user string, want bool) error {
	_, err := tx.Exec(ctx, `
		INSERT INTO subscriptions (room_id, user_id, subscribed, origin_node)
		VALUES ($1, $2, $3, $4)
		ON CONFLICT (room_id, user_id) DO UPDATE
		SET subscribed = EXCLUDED.subscribed, origin_node = EXCLUDED.origin_node
		WHERE subscriptions.subscribed IS DISTINCT FROM EXCLUDED.subscribed`,
		roomID, user, want, node)
	return err
}

func (s *Store) ListSubscribers(ctx context.Context, roomID uuid.UUID) ([]string, error) {
	var users []string
	err := s.query(ctx, func(ctx context.Context, q querier) error {
		if err := roomExists(ctx, q, roomID); err != nil {
			return err
		}
		rows, err := q.Query(ctx, `SELECT user_id FROM subscriptions
			WHERE room_id = $1 AND subscribed ORDER BY user_id`, roomID)
		if err != nil {
			return err
		}
		users, err = pgx.CollectRows(rows, pgx.RowTo[string])
		return err
	})
	if users == nil {
		users = []string{} // JSON [] not null
	}
	return users, err
}
