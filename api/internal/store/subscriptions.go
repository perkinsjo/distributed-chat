package store

import (
	"context"
	"errors"
	"time"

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
	return s.inTx(ctx, func(ctx context.Context, tx pgx.Tx) error {
		if err := roomExists(ctx, tx, roomID); err != nil {
			return err
		}
		return setSubscription(ctx, tx, roomID, user, want)
	})
}

func setSubscription(ctx context.Context, tx pgx.Tx, roomID uuid.UUID, user string, want bool) error {
	_, err := tx.Exec(ctx, `
		INSERT INTO subscriptions (room_id, user_id, subscribed, origin_node)
		VALUES ($1, $2, $3, `+originNode+`)
		ON CONFLICT (room_id, user_id) DO UPDATE
		SET subscribed = EXCLUDED.subscribed, origin_node = EXCLUDED.origin_node
		WHERE subscriptions.subscribed IS DISTINCT FROM EXCLUDED.subscribed`,
		roomID, user, want)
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

func (s *Store) Inbox(ctx context.Context, user string, p Page) ([]InboxEntry, bool, error) {
	var out []InboxEntry
	err := s.query(ctx, func(ctx context.Context, q querier) error {
		rows, err := q.Query(ctx, `
			SELECT r.id, r.name, r.created_by, r.created_at, m.id, m.sender, m.body, m.created_at
			FROM subscriptions s
			JOIN rooms r ON r.id = s.room_id
			LEFT JOIN LATERAL (SELECT * FROM messages
			                   WHERE room_id = r.id ORDER BY id DESC LIMIT 1) m ON true
			WHERE s.user_id = $1 AND s.subscribed
			  AND ($2::uuid IS NULL OR coalesce(m.id, r.id) < $2)
			  AND ($3::text = '' OR r.name ILIKE $3)
			ORDER BY coalesce(m.id, r.id) DESC
			LIMIT $4`, user, p.Before, likePattern(p.Q), p.Limit+1)
		if err != nil {
			return err
		}
		out, err = pgx.CollectRows(rows, scanInboxEntry)
		return err
	})
	if err != nil {
		return nil, false, err
	}
	out, more := trimPage(out, p.Limit)
	return out, more, nil
}

func scanInboxEntry(row pgx.CollectableRow) (InboxEntry, error) {
	var e InboxEntry
	var id *uuid.UUID
	var sender, body *string
	var at *time.Time
	err := row.Scan(&e.Room.ID, &e.Room.Name, &e.Room.CreatedBy, &e.Room.CreatedAt, &id, &sender, &body, &at)
	if err == nil && id != nil {
		e.LastMessage = &Message{ID: *id, RoomID: e.Room.ID, Sender: *sender, Body: *body, CreatedAt: *at}
	}
	return e, err
}

func (s *Store) SubscribedAmong(ctx context.Context, roomID uuid.UUID, users []string) ([]string, error) {
	byHome := map[int][]string{}
	for _, u := range users {
		home := s.cluster.home(WithAffinity(ctx, u))
		byHome[home] = append(byHome[home], u)
	}
	var out []string
	var errs []error
	for _, group := range byHome {
		var found []string
		err := s.query(WithAffinity(ctx, group[0]), func(ctx context.Context, q querier) error {
			rows, err := q.Query(ctx, `SELECT user_id FROM subscriptions
				WHERE room_id = $1 AND subscribed AND user_id = ANY($2)`, roomID, group)
			if err != nil {
				return err
			}
			found, err = pgx.CollectRows(rows, pgx.RowTo[string])
			return err
		})
		out, errs = append(out, found...), append(errs, err)
	}
	return out, errors.Join(errs...)
}
