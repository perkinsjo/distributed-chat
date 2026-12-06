// Package gateway is the realtime WebSocket service (GET /ws in api_doc.yaml). Every
// instance hears every event from Redis and pushes it to the users connected to that
// instance who are subscribed to the event's room.
package gateway

import (
	"context"
	"encoding/json"
	"log/slog"
	"net/http"
	"strings"
	"sync"
	"time"
	"unicode"
	"unicode/utf8"

	"chat-api/internal/events"
	"chat-api/internal/store"

	"github.com/coder/websocket"
)

const (
	pingEvery    = 20 * time.Second // well under the ALB's 60 s idle timeout
	pongWait     = 10 * time.Second
	writeTimeout = 5 * time.Second
	sendBuffer   = 64 // events queued per socket before new ones are dropped
)

type client struct {
	user string
	send chan []byte
}

type Hub struct {
	store *store.Store
	log   *slog.Logger
	mu    sync.RWMutex
	conns map[string]map[*client]struct{}
}

func NewHub(st *store.Store, log *slog.Logger) *Hub {
	return &Hub{store: st, log: log, conns: map[string]map[*client]struct{}{}}
}

func (h *Hub) add(c *client) {
	h.mu.Lock()
	defer h.mu.Unlock()
	if h.conns[c.user] == nil {
		h.conns[c.user] = map[*client]struct{}{}
	}
	h.conns[c.user][c] = struct{}{}
}

func (h *Hub) remove(c *client) {
	h.mu.Lock()
	defer h.mu.Unlock()
	delete(h.conns[c.user], c)
	if len(h.conns[c.user]) == 0 {
		delete(h.conns, c.user)
	}
}

func (h *Hub) users() []string {
	h.mu.RLock()
	defer h.mu.RUnlock()
	out := make([]string, 0, len(h.conns))
	for u := range h.conns {
		out = append(out, u)
	}
	return out
}

// Dispatch pushes one event from Redis to the local users subscribed to its room.
func (h *Hub) Dispatch(ctx context.Context, payload []byte) {
	var ev events.RealtimeEvent
	if err := json.Unmarshal(payload, &ev); err != nil {
		h.log.Warn("bad event", "err", err)
		return
	}
	targets, err := h.store.SubscribedAmong(ctx, ev.RoomID, h.users())
	if err != nil {
		h.log.Warn("subscriber lookup failed, some pushes skipped", "err", err)
	}
	h.mu.RLock()
	defer h.mu.RUnlock()
	for _, u := range targets {
		for c := range h.conns[u] {
			select {
			case c.send <- payload:
			default:
				h.log.Warn("slow client, event dropped", "user", u)
			}
		}
	}
}

// ServeWS upgrades GET /ws?user=alice to a push-only WebSocket.
func (h *Hub) ServeWS(w http.ResponseWriter, r *http.Request) {
	user := r.Header.Get("X-User-ID")
	if user == "" {
		user = r.URL.Query().Get("user")
	}
	if !validUser(user) {
		w.Header().Set("Content-Type", "application/json")
		w.WriteHeader(http.StatusBadRequest)
		_, _ = w.Write([]byte(`{"error":{"code":"missing_identity","message":"set ?user= or X-User-ID to a valid user id"}}`))
		return
	}
	conn, err := websocket.Accept(w, r, &websocket.AcceptOptions{InsecureSkipVerify: true})
	if err != nil {
		return
	}
	defer conn.CloseNow()

	c := &client{user: user, send: make(chan []byte, sendBuffer)}
	h.add(c)
	defer h.remove(c)
	h.log.Info("ws connected", "user", user)
	defer h.log.Info("ws disconnected", "user", user)

	ctx, cancel := context.WithCancel(r.Context())
	defer cancel()
	go func() {
		defer cancel()
		for {
			if _, _, err := conn.Read(ctx); err != nil {
				return
			}
		}
	}()

	ping := time.NewTicker(pingEvery)
	defer ping.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case msg := <-c.send:
			wctx, done := context.WithTimeout(ctx, writeTimeout)
			err := conn.Write(wctx, websocket.MessageText, msg)
			done()
			if err != nil {
				return
			}
		case <-ping.C:
			pctx, done := context.WithTimeout(ctx, pongWait)
			err := conn.Ping(pctx)
			done()
			if err != nil {
				return
			}
		}
	}
}

// validUser applies the API's user id rules. One name Postgres can't store would make the
// subscriber lookup fail for everyone else in the same query.
func validUser(u string) bool {
	return u != "" && utf8.ValidString(u) && utf8.RuneCountInString(u) <= 64 &&
		!strings.ContainsFunc(u, unicode.IsControl)
}
