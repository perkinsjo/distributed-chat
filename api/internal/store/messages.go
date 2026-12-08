package store

import (
	"context"
	"errors"
	"regexp"
	"slices"

	"github.com/google/uuid"
	"github.com/jackc/pgx/v5"
)

const messageCols = `id, room_id, sender, body, created_at`

func scanMessage(row pgx.Row) (Message, error) {
	var m Message
	err := row.Scan(&m.ID, &m.RoomID, &m.Sender, &m.Body, &m.CreatedAt)
	return m, err
}

func (s *Store) SendMessage(ctx context.Context, in Message) (out Message, created bool, err error) {
	err = s.inTx(ctx, func(ctx context.Context, tx pgx.Tx) error {
		if err := roomExists(ctx, tx, in.RoomID); err != nil {
			return err
		}
		out, err = scanMessage(tx.QueryRow(ctx, `
			INSERT INTO messages (id, room_id, sender, body, created_at, origin_node)
			VALUES ($1, $2, $3, $4, $5, `+originNode+`)
			ON CONFLICT (id) DO NOTHING
			RETURNING `+messageCols,
			in.ID, in.RoomID, in.Sender, in.Body, in.CreatedAt))

		if errors.Is(err, pgx.ErrNoRows) {
			created = false
			out, err = scanMessage(tx.QueryRow(ctx, `SELECT `+messageCols+` FROM messages WHERE id = $1`, in.ID))
			if err != nil {
				return err
			}
			if out.RoomID != in.RoomID || out.Sender != in.Sender || out.Body != in.Body {
				return ErrConflict
			}
			return nil // spec: a repeated send does not change the subscription
		}
		if err != nil {
			return err
		}
		created = true
		return setSubscription(ctx, tx, in.RoomID, in.Sender, true)
	})
	return out, created, err
}

func (s *Store) GetMessage(ctx context.Context, roomID, id uuid.UUID) (m Message, err error) {
	err = s.query(ctx, func(ctx context.Context, q querier) error {
		if err := roomExists(ctx, q, roomID); err != nil {
			return err
		}
		m, err = scanMessage(q.QueryRow(ctx, `SELECT `+messageCols+` FROM messages
			WHERE id = $1 AND room_id = $2`, id, roomID))
		if errors.Is(err, pgx.ErrNoRows) {
			return ErrMessageNotFound
		}
		return err
	})
	return m, err
}

func (s *Store) ListMessages(ctx context.Context, roomID uuid.UUID, p Page) ([]Message, bool, *SyncToken, error) {
	var msgs []Message
	var tok *SyncToken
	err := s.queryNode(ctx, func(ctx context.Context, q querier, node int16) error {
		if err := roomExists(ctx, q, roomID); err != nil {
			return err
		}
		tok = nil // reset if a failed attempt on another node set it
		if p.Before == nil && p.After == nil && p.Q == "" {
			tok = &SyncToken{Node: node}
			if err := q.QueryRow(ctx, `SELECT coalesce(max(changed_seq), 0) FROM messages WHERE room_id = $1`,
				roomID).Scan(&tok.Seq); err != nil {
				return err
			}
		}
		var rows pgx.Rows
		var err error
		if p.After != nil {
			rows, err = q.Query(ctx, `SELECT `+messageCols+` FROM messages
				WHERE room_id = $1 AND id > $2 AND ($4::text = '' OR body ILIKE $4)
				ORDER BY id ASC LIMIT $3`, roomID, p.After, p.Limit+1, likePattern(p.Q))
		} else {
			rows, err = q.Query(ctx, `SELECT `+messageCols+` FROM messages
				WHERE room_id = $1 AND ($2::uuid IS NULL OR id < $2) AND ($4::text = '' OR body ILIKE $4)
				ORDER BY id DESC LIMIT $3`, roomID, p.Before, p.Limit+1, likePattern(p.Q))
		}
		if err != nil {
			return err
		}
		msgs, err = pgx.CollectRows(rows, func(r pgx.CollectableRow) (Message, error) { return scanMessage(r) })
		return err
	})
	if err != nil {
		return nil, false, tok, err
	}
	msgs, more := trimPage(msgs, p.Limit)
	if p.After != nil {
		slices.Reverse(msgs) // fetched oldest-first, spec says newest-first
	}
	return msgs, more, tok, nil
}

func (s *Store) ListChanges(ctx context.Context, roomID uuid.UUID, since SyncToken, limit int) ([]Message, bool, SyncToken, error) {
	type arrival struct {
		Message
		seq int64
	}
	var got []arrival
	err := s.queryNode(ctx, func(ctx context.Context, q querier, node int16) error {
		if err := roomExists(ctx, q, roomID); err != nil {
			return err
		}
		if node != since.Node {
			return ErrSyncTokenExpired
		}
		rows, err := q.Query(ctx, `SELECT `+messageCols+`, changed_seq FROM messages
			WHERE room_id = $1 AND changed_seq > $2 ORDER BY changed_seq ASC LIMIT $3`,
			roomID, since.Seq, limit+1)
		if err != nil {
			return err
		}
		got, err = pgx.CollectRows(rows, func(r pgx.CollectableRow) (arrival, error) {
			var a arrival
			err := r.Scan(&a.ID, &a.RoomID, &a.Sender, &a.Body, &a.CreatedAt, &a.seq)
			return a, err
		})
		return err
	})
	if err != nil {
		return nil, false, since, err
	}
	got, more := trimPage(got, limit)
	next := since
	msgs := make([]Message, len(got))
	for i, a := range got {
		msgs[i] = a.Message
		next.Seq = a.seq // rows are in changed_seq order, so the last one is the newest position
	}
	return msgs, more, next, nil
}

// Mentions finds "@user" as a whole word, in any case, in the rooms the user is subscribed to.
func (s *Store) Mentions(ctx context.Context, user string, p Page) ([]Mention, bool, error) {
	pattern := `(^|[^[:alnum:]_])@` + regexp.QuoteMeta(user) + `([^[:alnum:]_]|$)`
	var out []Mention
	err := s.query(ctx, func(ctx context.Context, q querier) error {
		rows, err := q.Query(ctx, `
			SELECT r.id, r.name, r.created_by, r.created_at, m.id, m.room_id, m.sender, m.body, m.created_at
			FROM messages m
			JOIN subscriptions s ON s.room_id = m.room_id AND s.user_id = $1 AND s.subscribed
			JOIN rooms r ON r.id = m.room_id
			WHERE m.sender <> $1 AND m.body ~* $2
			  AND ($3::uuid IS NULL OR m.id < $3)
			  AND ($4::text = '' OR m.body ILIKE $4)
			ORDER BY m.id DESC
			LIMIT $5`, user, pattern, p.Before, likePattern(p.Q), p.Limit+1)
		if err != nil {
			return err
		}
		out, err = pgx.CollectRows(rows, func(row pgx.CollectableRow) (Mention, error) {
			var x Mention
			err := row.Scan(&x.Room.ID, &x.Room.Name, &x.Room.CreatedBy, &x.Room.CreatedAt,
				&x.Message.ID, &x.Message.RoomID, &x.Message.Sender, &x.Message.Body, &x.Message.CreatedAt)
			return x, err
		})
		return err
	})
	if err != nil {
		return nil, false, err
	}
	out, more := trimPage(out, p.Limit)
	return out, more, nil
}
