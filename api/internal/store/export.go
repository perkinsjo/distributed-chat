package store

import (
	"context"
	"slices"
)

// Exported for the tests in internal/test/store, which live in a separate package.

// NewClusterFromNodes builds a Cluster over existing nodes without connecting to or
// health-checking them. It is enough for routing (Ordered); Do also needs Node.Pool
// and an attempt timeout, so use NewCluster for real traffic.
func NewClusterFromNodes(preferred int16, nodes ...*Node) *Cluster {
	c := &Cluster{preferred: preferred, nodes: slices.Clone(nodes)}
	slices.SortFunc(c.nodes, func(a, b *Node) int { return int(a.ID) - int(b.ID) })
	return c
}

// Ordered returns the nodes in the order Do would try them for ctx.
func (c *Cluster) Ordered(ctx context.Context) []*Node { return c.ordered(ctx) }

// SetHealthy overrides the node's last known health.
func (n *Node) SetHealthy(ok bool) { n.healthy.Store(ok) }
