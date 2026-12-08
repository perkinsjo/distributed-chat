package store_test

import (
	"context"
	"testing"

	"chat-api/internal/store"
)

func TestSyncTokenRoundTrip(t *testing.T) {
	ok := []string{"v1.1.0", "v1.3.987654321"}
	for _, s := range ok {
		tok, err := store.ParseSyncToken(s)
		if err != nil || tok.String() != s {
			t.Errorf("ParseSyncToken(%q) = %v, %v", s, tok, err)
		}
	}
	bad := []string{"", "v1.1", "v2.1.5", "v1.0.5", "v1.1.-1", "v1.+1.5", "v1.01.5", "v1.1.5.6", "v1.x.5"}
	for _, s := range bad {
		if _, err := store.ParseSyncToken(s); err == nil {
			t.Errorf("ParseSyncToken(%q) should fail", s)
		}
	}
}

// testCluster builds a Cluster with three healthy nodes (IDs 1, 2, 3) and no real
// pools: Ordered() only looks at IDs and health. nodes[i] has ID i+1.
func testCluster(preferred int16) (*store.Cluster, []*store.Node) {
	var nodes []*store.Node
	for _, id := range []int16{1, 2, 3} {
		n := &store.Node{ID: id}
		n.SetHealthy(true)
		nodes = append(nodes, n)
	}
	return store.NewClusterFromNodes(preferred, nodes...), nodes
}

func ids(nodes []*store.Node) []int16 {
	out := make([]int16, len(nodes))
	for i, n := range nodes {
		out[i] = n.ID
	}
	return out
}

func TestAffinitySameUserSameNode(t *testing.T) {
	c, _ := testCluster(0)
	ctx := store.WithAffinity(context.Background(), "alice")
	first := c.Ordered(ctx)[0].ID
	for range 10 {
		if got := c.Ordered(ctx)[0].ID; got != first {
			t.Fatalf("alice moved from node %d to %d", first, got)
		}
	}
	seen := map[int16]bool{}
	for _, u := range []string{"alice", "bob", "carol", "dave", "erin", "frank", "grace", "heidi"} {
		seen[c.Ordered(store.WithAffinity(context.Background(), u))[0].ID] = true
	}
	if len(seen) < 2 {
		t.Fatalf("8 users all landed on one node: %v", seen)
	}
}

func TestAffinityFailsOverToNextHealthy(t *testing.T) {
	c, nodes := testCluster(0)
	ctx := store.WithAffinity(context.Background(), "alice")
	order := ids(c.Ordered(ctx))
	nodes[order[0]-1].SetHealthy(false) // alice's home node goes down
	got := ids(c.Ordered(ctx))
	if got[0] != order[1] || got[2] != order[0] {
		t.Fatalf("want next node %d first and the down node %d last, got %v", order[1], order[0], got)
	}
}

func TestPreferredNodeOverridesAffinity(t *testing.T) {
	c, _ := testCluster(2)
	for _, u := range []string{"alice", "bob", "carol"} {
		if got := c.Ordered(store.WithAffinity(context.Background(), u))[0].ID; got != 2 {
			t.Fatalf("%s: want node 2 first, got %d", u, got)
		}
	}
}
