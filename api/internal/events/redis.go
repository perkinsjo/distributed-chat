package events

import (
	"context"
	"encoding/json"
	"time"

	"github.com/redis/go-redis/v9"
)

// Channel is the one Redis pub/sub channel every gateway listens on.
const Channel = "chat.events"

type Redis struct{ c *redis.Client }

// NewRedis does not connect yet, so the API starts (and keeps working) without Redis.
func NewRedis(addr string) *Redis {
	return &Redis{c: redis.NewClient(&redis.Options{
		Addr:                  addr,
		DialTimeout:           time.Second,
		ContextTimeoutEnabled: true,
		MaxRetries:            -1, // pushes are best effort; clients catch up with ?since=
	})}
}

func (r *Redis) Publish(ctx context.Context, ev RealtimeEvent) error {
	b, err := json.Marshal(ev)
	if err != nil {
		return err
	}
	return r.c.Publish(ctx, Channel, b).Err()
}

func (r *Redis) Close() error { return r.c.Close() }
