package main

import (
	"context"
	"fmt"
	"os"
	"os/signal"
	"syscall"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"
)

func main() {
	peers := getPeers()

	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()

	localPool, err := connectLocal(ctx)
	if err != nil {
		fmt.Printf("Error connecting local: %s\n", err.Error())
		return
	}
	pools, err := connectPeers(ctx, peers)
	if err != nil {
		fmt.Printf("Error connecting peers: %s\n", err.Error())
		return
	}

	fmt.Println("Connections successful, starting sync loops")
	// One loop per peer, so an unreachable peer can't hold up syncing with the others
	for node, pool := range pools {
		go syncPeer(ctx, localPool, node, pool)
	}
	<-ctx.Done()
}

// repeatedly syncs with a single peer until ctx is cancelled
func syncPeer(ctx context.Context, localPool *pgxpool.Pool, node int16, pool *pgxpool.Pool) {
	for {
		// Errors are printed, but execution continues
		syncMessges(ctx, localPool, node, pool)
		syncRooms(ctx, localPool, node, pool)
		syncSubscriptions(ctx, localPool, node, pool)

		// wait 1 second before repeating
		select {
		case <-ctx.Done():
			return
		case <-time.After(time.Second):
		}
	}
}
