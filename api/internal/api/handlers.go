package api

import (
	"chat-api/internal/events"
	"chat-api/internal/store"
	"context"
	"net/http"
	"time"

	"github.com/google/uuid"
)

// ---------- rooms ----------

type createRoomRequest struct {
	ID   string `json:"id"`
	Name string `json:"name"`
}

func (s *Server) createRoom(w http.ResponseWriter, r *http.Request) error {
	var req createRoomRequest
	if err := decodeJSON(w, r, &req); err != nil {
		return err
	}
	if err := checkText("name", req.Name, 1, maxRoomName, false); err != nil {
		return err
	}
	id, err := uuid.NewV7() // generated once, BEFORE any DB attempt, so failover retries reuse it
	if req.ID != "" {
		id, err = parseUUIDv7(req.ID)
	}
	if err != nil {
		return badRequest(codeInvalidRequest, "id: "+err.Error())
	}

	room, created, err := s.store.CreateRoom(r.Context(), store.Room{
		ID: id, Name: req.Name, CreatedBy: userFrom(r), CreatedAt: store.Now(),
	})
	if err != nil {
		return err
	}
	if created {
		w.Header().Set("Location", "/rooms/"+room.ID.String())
	}
	writeJSON(w, createdOrOK(created), room)
	return nil
}

func (s *Server) listRooms(w http.ResponseWriter, r *http.Request) error {
	subscribed, err := parseBool(r, "subscribed")
	if err != nil {
		return err
	}
	page, err := parsePage(r, false)
	if err != nil {
		return err
	}
	rooms, more, err := s.store.ListRooms(r.Context(), userFrom(r), subscribed, page)
	if err != nil {
		return err
	}
	writeJSON(w, http.StatusOK, map[string]any{"rooms": nonNil(rooms), "has_more": more})
	return nil
}

func (s *Server) getRoom(w http.ResponseWriter, r *http.Request) error {
	id, err := pathRoomID(r)
	if err != nil {
		return err
	}
	room, err := s.store.GetRoom(r.Context(), id)
	if err != nil {
		return err
	}
	writeJSON(w, http.StatusOK, room)
	return nil
}

func (s *Server) roomStats(w http.ResponseWriter, r *http.Request) error {
	id, err := pathRoomID(r)
	if err != nil {
		return err
	}
	stats, err := s.store.GetRoomStats(r.Context(), id)
	if err != nil {
		return err
	}
	writeJSON(w, http.StatusOK, stats)
	return nil
}

// ---------- messages ----------

type sendMessageRequest struct {
	ID   string `json:"id"` // required
	Body string `json:"body"`
}

func (s *Server) sendMessage(w http.ResponseWriter, r *http.Request) error {
	roomID, err := pathRoomID(r)
	if err != nil {
		return err
	}
	var req sendMessageRequest
	if err := decodeJSON(w, r, &req); err != nil {
		return err
	}
	if req.ID == "" {
		return badRequest(codeInvalidRequest, "id is required (client-generated UUIDv7)")
	}
	id, err := parseUUIDv7(req.ID)
	if err != nil {
		return badRequest(codeInvalidRequest, "id: "+err.Error())
	}
	if err := checkText("body", req.Body, 1, maxMessageLen, true); err != nil {
		return err
	}

	msg, created, err := s.store.SendMessage(r.Context(), store.Message{
		ID: id, RoomID: roomID, Sender: userFrom(r), Body: req.Body, CreatedAt: store.Now(),
	})
	if err != nil {
		return err
	}
	if created {
		go s.publish(r.Context(), events.RealtimeEvent{Type: events.MessageCreated, RoomID: roomID, Message: &msg})
	}
	writeJSON(w, createdOrOK(created), msg)
	return nil
}

func (s *Server) typing(w http.ResponseWriter, r *http.Request) error {
	roomID, err := pathRoomID(r)
	if err != nil {
		return err
	}
	go s.publish(r.Context(), events.RealtimeEvent{Type: events.Typing, RoomID: roomID, User: userFrom(r)})
	w.WriteHeader(http.StatusNoContent)
	return nil
}

func (s *Server) publish(ctx context.Context, ev events.RealtimeEvent) {
	ctx, cancel := context.WithTimeout(context.WithoutCancel(ctx), 500*time.Millisecond)
	defer cancel()
	if err := s.pub.Publish(ctx, ev); err != nil {
		s.log.Warn("publish failed", "type", ev.Type, "room_id", ev.RoomID, "err", err)
	}
}

func (s *Server) listMessages(w http.ResponseWriter, r *http.Request) error {
	roomID, err := pathRoomID(r)
	if err != nil {
		return err
	}
	page, err := parsePage(r, true)
	if err != nil {
		return err
	}
	var msgs []store.Message
	var more bool
	var tok *store.SyncToken // only the newest page and since= responses carry one
	if page.Since != nil {
		var next store.SyncToken
		msgs, more, next, err = s.store.ListChanges(r.Context(), roomID, *page.Since, page.Limit)
		tok = &next
	} else {
		msgs, more, tok, err = s.store.ListMessages(r.Context(), roomID, page)
	}
	if err != nil {
		return err
	}
	resp := map[string]any{"messages": nonNil(msgs), "has_more": more}
	if tok != nil {
		resp["sync_token"] = tok.String()
	}
	writeJSON(w, http.StatusOK, resp)
	return nil
}

func (s *Server) getMessage(w http.ResponseWriter, r *http.Request) error {
	roomID, err := pathRoomID(r)
	if err != nil {
		return err
	}
	id, err := pathMessageID(r)
	if err != nil {
		return err
	}
	msg, err := s.store.GetMessage(r.Context(), roomID, id)
	if err != nil {
		return err
	}
	writeJSON(w, http.StatusOK, msg)
	return nil
}

// ---------- subscriptions ----------

func (s *Server) subscribe(w http.ResponseWriter, r *http.Request) error {
	return s.setSubscription(w, r, s.store.Subscribe)
}

func (s *Server) unsubscribe(w http.ResponseWriter, r *http.Request) error {
	return s.setSubscription(w, r, s.store.Unsubscribe)
}

func (s *Server) setSubscription(w http.ResponseWriter, r *http.Request,
	op func(context.Context, uuid.UUID, string) error) error {
	roomID, err := pathRoomID(r)
	if err != nil {
		return err
	}
	if err := op(r.Context(), roomID, userFrom(r)); err != nil {
		return err
	}
	w.WriteHeader(http.StatusNoContent)
	return nil
}

func (s *Server) listSubscribers(w http.ResponseWriter, r *http.Request) error {
	roomID, err := pathRoomID(r)
	if err != nil {
		return err
	}
	users, err := s.store.ListSubscribers(r.Context(), roomID)
	if err != nil {
		return err
	}
	writeJSON(w, http.StatusOK, map[string]any{"subscribers": users})
	return nil
}

func (s *Server) inbox(w http.ResponseWriter, r *http.Request) error {
	page, err := parsePage(r, false)
	if err != nil {
		return err
	}
	rooms, more, err := s.store.Inbox(r.Context(), userFrom(r), page)
	if err != nil {
		return err
	}
	writeJSON(w, http.StatusOK, map[string]any{"rooms": nonNil(rooms), "has_more": more})
	return nil
}

func (s *Server) mentions(w http.ResponseWriter, r *http.Request) error {
	page, err := parsePage(r, false)
	if err != nil {
		return err
	}
	mentions, more, err := s.store.Mentions(r.Context(), userFrom(r), page)
	if err != nil {
		return err
	}
	writeJSON(w, http.StatusOK, map[string]any{"mentions": nonNil(mentions), "has_more": more})
	return nil
}

func nonNil[T any](s []T) []T {
	if s == nil {
		return []T{}
	}
	return s
}
