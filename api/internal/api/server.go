package api

import (
	"chat-api/internal/events"
	"chat-api/internal/store"
	"log/slog"
	"net/http"
	"sync/atomic"
)

type Server struct {
	store    *store.Store
	cluster  *store.Cluster
	pub      events.Publisher
	log      *slog.Logger
	draining atomic.Bool
}

func NewServer(st *store.Store, c *store.Cluster, pub events.Publisher, log *slog.Logger) *Server {
	return &Server{store: st, cluster: c, pub: pub, log: log}
}

func (s *Server) StartDraining() { s.draining.Store(true) }

func (s *Server) Routes() http.Handler {
	mux := http.NewServeMux()
	api := func(h handlerFunc) http.Handler { return s.withIdentity(s.handle(h)) }

	mux.Handle("POST /rooms", api(s.createRoom))
	mux.Handle("GET /rooms", api(s.listRooms))
	mux.Handle("GET /rooms/{roomId}", api(s.getRoom))
	mux.Handle("GET /rooms/{roomId}/messages", api(s.listMessages))
	mux.Handle("POST /rooms/{roomId}/messages", api(s.sendMessage))
	mux.Handle("PUT /rooms/{roomId}/subscription", api(s.subscribe))
	mux.Handle("DELETE /rooms/{roomId}/subscription", api(s.unsubscribe))
	mux.Handle("GET /rooms/{roomId}/subscribers", api(s.listSubscribers))
	mux.Handle("GET /rooms/{roomId}/messages/{messageId}", api(s.getMessage))
	mux.Handle("GET /rooms/{roomId}/stats", api(s.roomStats))
	mux.Handle("POST /rooms/{roomId}/typing", api(s.typing))
	mux.Handle("GET /me/rooms", api(s.inbox))
	mux.Handle("GET /me/mentions", api(s.mentions))
	mux.HandleFunc("GET /healthz", s.healthz) // no identity required

	return s.withRecover(s.withLogging(mux))
}

func (s *Server) healthz(w http.ResponseWriter, r *http.Request) {
	status := http.StatusOK
	if s.draining.Load() || !s.cluster.AnyHealthy() {
		status = http.StatusServiceUnavailable
	}
	writeJSON(w, status, map[string]any{
		"status":   http.StatusText(status),
		"draining": s.draining.Load(),
		"db_nodes": s.cluster.Status(),
	})
}
