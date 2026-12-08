package store

import (
	"chat-api/internal/config"
	"context"
	"errors"
	"fmt"
	"hash/fnv"
	"io"
	"log/slog"
	"net"
	"slices"
	"strings"
	"sync/atomic"
	"time"

	"github.com/jackc/pgx/v5/pgconn"
	"github.com/jackc/pgx/v5/pgxpool"
)

var ErrUnavailable = errors.New("no database node available")

// Node is one Postgres leader plus its connection pool and last known health.
// ID is the number from DB_NODES; it picks the home node and labels sync tokens.
type Node struct {
	ID       int16
	Pool     *pgxpool.Pool
	healthy  atomic.Bool
	idWarned atomic.Bool // logged once that node_info.node_id != ID
}

func (n *Node) Healthy() bool { return n.healthy.Load() }

type Cluster struct {
	nodes          []*Node
	preferred      int16 // DB_PREFERRED_NODE; 0 = per-user affinity
	attemptTimeout time.Duration
	log            *slog.Logger
}

func NewCluster(ctx context.Context, cfg config.Config, log *slog.Logger) (*Cluster, error) {
	c := &Cluster{attemptTimeout: cfg.AttemptTimeout, preferred: cfg.PreferredNode, log: log}
	for _, dn := range cfg.DBNodes {
		pc, err := pgxpool.ParseConfig(dn.DSN)
		if err != nil {
			return nil, fmt.Errorf("node %d: bad DSN: %w", dn.ID, err)
		}
		pc.MaxConns = cfg.DBMaxConns
		pc.ConnConfig.ConnectTimeout = cfg.AttemptTimeout
		pool, err := pgxpool.NewWithConfig(ctx, pc) // lazy: does not connect yet
		if err != nil {
			return nil, fmt.Errorf("node %d: %w", dn.ID, err)
		}
		n := &Node{ID: dn.ID, Pool: pool}
		n.healthy.Store(true) // optimistic until the first check says otherwise
		c.nodes = append(c.nodes, n)
	}
	// Same order in every API task, so hash(user) picks the same node everywhere.
	slices.SortFunc(c.nodes, func(a, b *Node) int { return int(a.ID) - int(b.ID) })
	c.checkAll(ctx)
	return c, nil
}

type affinityKey struct{}

func WithAffinity(ctx context.Context, user string) context.Context {
	return context.WithValue(ctx, affinityKey{}, user)
}

func (c *Cluster) home(ctx context.Context) int {
	if c.preferred != 0 {
		for i, n := range c.nodes {
			if n.ID == c.preferred {
				return i
			}
		}
	}
	user, _ := ctx.Value(affinityKey{}).(string)
	h := fnv.New32a()
	h.Write([]byte(user))
	return int(h.Sum32() % uint32(len(c.nodes)))
}

func (c *Cluster) Do(ctx context.Context, fn func(ctx context.Context, n *Node) error) error {
	var lastErr error
	for _, n := range c.ordered(ctx) {
		attemptCtx, cancel := context.WithTimeout(ctx, c.attemptTimeout)
		err := fn(attemptCtx, n)
		cancel()
		if !isNodeFailure(ctx, err) {
			return err // success, or an answer from the DB (not found, conflict, ...)
		}
		if n.healthy.Swap(false) {
			c.log.Warn("db node marked down", "node", n.ID, "err", err)
		}
		lastErr = err
	}
	return fmt.Errorf("%w: %v", ErrUnavailable, lastErr)
}

func (c *Cluster) ordered(ctx context.Context) []*Node {
	start, n := c.home(ctx), len(c.nodes)
	out := make([]*Node, 0, n)
	for _, wantHealthy := range []bool{true, false} {
		for i := range n {
			if node := c.nodes[(start+i)%n]; node.Healthy() == wantHealthy {
				out = append(out, node)
			}
		}
	}
	return out
}

func (c *Cluster) RunHealthChecks(ctx context.Context, every time.Duration) {
	t := time.NewTicker(every)
	defer t.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-t.C:
			c.checkAll(ctx)
		}
	}
}

// checkAll reads node_info on every node. A node that can't answer it (down, or no
// schema yet) is marked down. A node_id that differs from the DB_NODES number is only
// logged: writes still get the right origin_node, but the configs disagree.
func (c *Cluster) checkAll(ctx context.Context) {
	for _, n := range c.nodes {
		pctx, cancel := context.WithTimeout(ctx, c.attemptTimeout)
		var dbID int16
		err := n.Pool.QueryRow(pctx, `SELECT node_id FROM node_info`).Scan(&dbID)
		cancel()
		was := n.healthy.Swap(err == nil)
		switch {
		case was && err != nil:
			c.log.Warn("db node down", "node", n.ID, "err", err)
		case !was && err == nil:
			c.log.Info("db node up", "node", n.ID)
		}
		if err == nil && dbID != n.ID && !n.idWarned.Swap(true) {
			c.log.Warn("db node_info.node_id does not match DB_NODES", "node", n.ID, "node_info", dbID)
		}
	}
}

func (c *Cluster) AnyHealthy() bool {
	for _, n := range c.nodes {
		if n.Healthy() {
			return true
		}
	}
	return false
}

func (c *Cluster) Status() map[string]string {
	m := make(map[string]string, len(c.nodes))
	for _, n := range c.nodes {
		s := "down"
		if n.Healthy() {
			s = "up"
		}
		m[fmt.Sprint(n.ID)] = s
	}
	return m
}

func (c *Cluster) Close() {
	for _, n := range c.nodes {
		n.Pool.Close()
	}
}

func isNodeFailure(parent context.Context, err error) bool {
	if err == nil || parent.Err() != nil {
		return false // success, or the client went away: never fail over for that
	}
	var pgErr *pgconn.PgError
	if errors.As(err, &pgErr) {
		// 08xxx connection exceptions; 57P01-03 admin shutdown / crash / cannot connect now
		return strings.HasPrefix(pgErr.Code, "08") ||
			pgErr.Code == "57P01" || pgErr.Code == "57P02" || pgErr.Code == "57P03"
	}
	var connErr *pgconn.ConnectError
	var netErr net.Error
	return errors.As(err, &connErr) ||
		errors.As(err, &netErr) ||
		errors.Is(err, context.DeadlineExceeded) || // our per-attempt timeout fired
		errors.Is(err, io.EOF) || errors.Is(err, io.ErrUnexpectedEOF) ||
		pgconn.Timeout(err) || pgconn.SafeToRetry(err)
}
