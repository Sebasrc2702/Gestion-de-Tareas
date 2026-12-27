package main

import (
	"bufio"
	"context"
	"encoding/json"
	"errors"
	"log"
	"net/http"
	"os"
	"os/signal"
	"strings"
	"syscall"
	"time"

	"github.com/Sebasrc2702/Gestion-de-Tareas/backend/internal/organizacion"
	"github.com/Sebasrc2702/Gestion-de-Tareas/backend/internal/platform/db"
	"github.com/Sebasrc2702/Gestion-de-Tareas/backend/internal/tareas"
	"github.com/go-chi/chi/v5"
	"github.com/go-chi/chi/v5/middleware"
	"github.com/jackc/pgx/v5/pgxpool"
)

const (
	defaultDatabaseURL = "postgres://tareas_user:change_me_local@localhost:5434/gestion_tareas?sslmode=disable"
	defaultPort        = "8080"
)

func main() {
	cargarDotEnv(".env", "backend/.env")

	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()

	databaseURL := envOrDefault("DATABASE_URL", defaultDatabaseURL)
	port := envOrDefault("PORT", defaultPort)

	pool, err := pgxpool.New(ctx, databaseURL)
	if err != nil {
		log.Fatalf("error al crear pool de PostgreSQL: %v", err)
	}
	defer pool.Close()

	pingCtx, cancelPing := context.WithTimeout(ctx, 5*time.Second)
	if err := pool.Ping(pingCtx); err != nil {
		cancelPing()
		log.Fatalf("error al conectar con PostgreSQL: %v", err)
	}
	cancelPing()

	queries := db.New(pool)
	tareasServicio := tareas.NuevoServicio(pool, queries).
		ConTranscriptor(tareas.NuevoTranscriptorCLI(os.Getenv("WHISPER_CMD")))
	tareasHandler := tareas.NuevoHandler(tareasServicio)
	orgServicio := organizacion.NuevoServicio(pool, queries)
	orgHandler := organizacion.NuevoHandler(orgServicio)

	r := chi.NewRouter()
	r.Use(middleware.RequestID)
	r.Use(middleware.Logger)
	r.Use(middleware.Recoverer)

	r.Get("/healthz", func(w http.ResponseWriter, r *http.Request) {
		hCtx, cancel := context.WithTimeout(r.Context(), 2*time.Second)
		defer cancel()

		w.Header().Set("Content-Type", "application/json; charset=utf-8")
		if err := pool.Ping(hCtx); err != nil {
			w.WriteHeader(http.StatusServiceUnavailable)
			_ = json.NewEncoder(w).Encode(map[string]string{"status": "unavailable"})
			return
		}
		w.WriteHeader(http.StatusOK)
		_ = json.NewEncoder(w).Encode(map[string]string{"status": "ok"})
	})

	r.Route("/api/v1", func(r chi.Router) {
		tareasHandler.RegistrarRutas(r)
		orgHandler.RegistrarRutas(r)
	})

	srv := &http.Server{
		Addr:              ":" + port,
		Handler:           r,
		ReadHeaderTimeout: 5 * time.Second,
		ReadTimeout:       10 * time.Second,
		WriteTimeout:      70 * time.Second,
		IdleTimeout:       60 * time.Second,
	}

	errCh := make(chan error, 1)
	go func() {
		log.Printf("API escuchando en :%s", port)
		if err := srv.ListenAndServe(); err != nil && !errors.Is(err, http.ErrServerClosed) {
			errCh <- err
		}
		close(errCh)
	}()

	select {
	case err := <-errCh:
		if err != nil {
			log.Fatalf("error en servidor HTTP: %v", err)
		}
	case <-ctx.Done():
		log.Println("señal recibida, cerrando servidor...")
		shutdownCtx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
		defer cancel()
		if err := srv.Shutdown(shutdownCtx); err != nil {
			log.Fatalf("error en cierre ordenado: %v", err)
		}
		log.Println("servidor detenido correctamente")
	}
}

func envOrDefault(key, fallback string) string {
	if v := os.Getenv(key); v != "" {
		return v
	}
	return fallback
}

// cargarDotEnv carga variables desde el primer archivo .env existente
// sin sobrescribir variables ya exportadas en el entorno.
func cargarDotEnv(rutas ...string) {
	for _, ruta := range rutas {
		f, err := os.Open(ruta)
		if err != nil {
			continue
		}
		defer func() { _ = f.Close() }()

		scanner := bufio.NewScanner(f)
		for scanner.Scan() {
			linea := strings.TrimSpace(scanner.Text())
			if linea == "" || strings.HasPrefix(linea, "#") {
				continue
			}
			linea = strings.TrimPrefix(linea, "export ")
			idx := strings.IndexByte(linea, '=')
			if idx <= 0 {
				continue
			}
			clave := strings.TrimSpace(linea[:idx])
			valor := strings.TrimSpace(linea[idx+1:])
			if len(valor) >= 2 &&
				((valor[0] == '"' && valor[len(valor)-1] == '"') ||
					(valor[0] == '\'' && valor[len(valor)-1] == '\'')) {
				valor = valor[1 : len(valor)-1]
			}
			if clave == "" {
				continue
			}
			if _, existe := os.LookupEnv(clave); !existe {
				_ = os.Setenv(clave, valor)
			}
		}
		return
	}
}
