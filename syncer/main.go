package main

import (
	"context"
	"fmt"
	"os"
	"os/signal"
	"syscall"
	"time"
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

	fmt.Println("Connections successful, starting sync loop")
	for {
		for node, pool := range pools {
			// Errors are printed, but execution continues
			syncMessges(ctx, localPool, node, pool)
			syncRooms(ctx, localPool, node, pool)
			syncSubscriptions(ctx, localPool, node, pool)

		}
		// wait 1 second before repeating
		select {
		case <-ctx.Done():
			return
		case <-time.After(1000):
		}
	}
}
