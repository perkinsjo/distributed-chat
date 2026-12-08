package events

import (
	"context"

	"chat-api/internal/store"

	"github.com/google/uuid"
)

const (
	MessageCreated = "message.created"
	Typing         = "typing"
)

// RealtimeEvent is what goes through Redis and out to the browsers.
type RealtimeEvent struct {
	Type    string         `json:"type"`
	RoomID  uuid.UUID      `json:"room_id"`
	Message *store.Message `json:"message,omitempty"` // message.created only
	User    string         `json:"user,omitempty"`    // typing only: who is typing
}

type Publisher interface {
	Publish(ctx context.Context, ev RealtimeEvent) error
	Close() error
}

// Noop is used when REDIS_ADDR is not set.
type Noop struct{}

func (Noop) Publish(context.Context, RealtimeEvent) error { return nil }
func (Noop) Close() error                                 { return nil }
