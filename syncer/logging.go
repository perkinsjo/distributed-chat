package main

import (
	"log"
	"time"
)

// Replication lag for rows newly inserted in one sync round: time from the row's
// original write (created_at) to its arrival on this node.
type lagStats struct {
	count    int
	sum, max time.Duration
}

func (s *lagStats) add(createdAt time.Time) {
	d := time.Since(createdAt)
	s.count++
	s.sum += d
	s.max = max(s.max, d)
}

func (s lagStats) log(table string, peer int16) {
	if s.count == 0 {
		return
	}
	log.Printf("replication_lag table=%s peer=%d rows=%d max_ms=%d avg_ms=%d",
		table, peer, s.count, s.max.Milliseconds(), (s.sum / time.Duration(s.count)).Milliseconds())
}
