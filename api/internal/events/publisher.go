package events

import (
	"chat-api/internal/store"
	"context"
)

// This is for Redis for later, but for now we just use a noop publisher.
// The idea is that we can publish events to a channel and have other services subscribe to them.
// For example, when a message is created, we can publish an event to a channel and have a service that listens to that channel and sends the message to the appropriate clients in real-time.

type RealtimeEvent struct {
	Type    string        `json:"type"` // always "message.created"
	Message store.Message `json:"message"`
}

type Publisher interface {
	MessageCreated(ctx context.Context, m store.Message) error
	Close() error
}

type Noop struct{}

func (Noop) MessageCreated(context.Context, store.Message) error { return nil }
func (Noop) Close() error                                        { return nil }
