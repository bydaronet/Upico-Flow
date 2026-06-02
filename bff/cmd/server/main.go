// Command server is the Upico-Flow BFF: it wires config, the Postgres pool,
// runs migrations, builds the v4 client + session manager, and serves the
// app-facing /v1 API.
package main

import (
	"context"
	"errors"
	"log"
	"net/http"
	"os"
	"os/signal"
	"syscall"
	"time"

	"github.com/bydaronet/upico-flow/bff/internal/auth"
	"github.com/bydaronet/upico-flow/bff/internal/config"
	"github.com/bydaronet/upico-flow/bff/internal/crypto"
	"github.com/bydaronet/upico-flow/bff/internal/httpapi"
	"github.com/bydaronet/upico-flow/bff/internal/ingest"
	"github.com/bydaronet/upico-flow/bff/internal/session"
	"github.com/bydaronet/upico-flow/bff/internal/storage"
	"github.com/bydaronet/upico-flow/bff/internal/store"
	"github.com/bydaronet/upico-flow/bff/internal/upico"
	"github.com/bydaronet/upico-flow/bff/internal/v5"
)

func main() {
	if err := run(); err != nil {
		log.Fatalf("fatal: %v", err)
	}
}

func run() error {
	cfg, err := config.Load()
	if err != nil {
		return err
	}

	ctx := context.Background()

	// Postgres + migrations.
	db, err := store.New(ctx, cfg.DatabaseURL)
	if err != nil {
		return err
	}
	defer db.Close()

	if err := store.Migrate(ctx, db); err != nil {
		return err
	}
	log.Printf("migrations applied")

	// Crypto for v4 credentials at rest.
	cipher, err := crypto.New(cfg.CredKey)
	if err != nil {
		return err
	}

	// v4 client + session manager (two-step wiring to break the cycle).
	v4Client := upico.NewClient(cfg.UpicoV4BaseURL, &http.Client{Timeout: 15 * time.Second}, nil, cfg.V4SessionTTL)
	sessMgr := session.NewManager(db.Users, db.V4Sessions, cipher, v4Client.Login)
	v4Client.SetProvider(sessMgr)

	// Auth managers.
	jwtMgr := auth.NewJWTManager(cfg.JWTSecret, cfg.AccessTokenTTL)
	refreshMgr := auth.NewRefreshManager(db.RefreshTokens, cfg.RefreshTokenTTL)

	// Blob store for ticket photos (Sprint 2).
	blob, err := storage.NewDiskStore(cfg.UploadDir)
	if err != nil {
		return err
	}

	router := httpapi.NewRouter(httpapi.Deps{
		Store:          db,
		Cipher:         cipher,
		JWT:            jwtMgr,
		Refresh:        refreshMgr,
		Upico:          v4Client,
		Blob:           blob,
		MaxUploadBytes: cfg.MaxUploadBytes,
		CORSOrigins:    cfg.CORSAllowedOrigins,
	})

	// v5 Company Brain ingest worker (Sprint 4). Disabled when V5_BASE_URL is
	// empty; events queue until it's configured.
	v5Client := v5.NewClient(cfg.V5BaseURL, cfg.V5APIKey, cfg.V5IngestPath, &http.Client{Timeout: 15 * time.Second})
	ingestWorker := ingest.NewWorker(db.Ingest, v5Client, 50, cfg.V5IngestInterval)
	workerCtx, cancelWorker := context.WithCancel(context.Background())
	defer cancelWorker()
	go ingestWorker.Start(workerCtx)

	srv := &http.Server{
		Addr:              cfg.HTTPAddr,
		Handler:           router,
		ReadHeaderTimeout: 10 * time.Second,
	}

	// Graceful shutdown.
	go func() {
		log.Printf("BFF listening on %s (v4=%s)", cfg.HTTPAddr, cfg.UpicoV4BaseURL)
		if err := srv.ListenAndServe(); err != nil && !errors.Is(err, http.ErrServerClosed) {
			log.Fatalf("http server: %v", err)
		}
	}()

	stop := make(chan os.Signal, 1)
	signal.Notify(stop, os.Interrupt, syscall.SIGTERM)
	<-stop

	shutdownCtx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	if err := srv.Shutdown(shutdownCtx); err != nil {
		return err
	}
	log.Printf("BFF stopped")
	return nil
}
