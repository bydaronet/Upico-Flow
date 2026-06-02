package httpapi

import (
	"net/http"

	"github.com/go-chi/chi/v5"
	"github.com/go-chi/chi/v5/middleware"

	"github.com/bydaronet/upico-flow/bff/internal/auth"
	"github.com/bydaronet/upico-flow/bff/internal/crypto"
	"github.com/bydaronet/upico-flow/bff/internal/storage"
	"github.com/bydaronet/upico-flow/bff/internal/store"
	"github.com/bydaronet/upico-flow/bff/internal/upico"
)

// Deps holds everything the HTTP handlers need.
type Deps struct {
	Store          *store.Store
	Cipher         *crypto.Cipher
	JWT            *auth.JWTManager
	Refresh        *auth.RefreshManager
	Upico          *upico.Client
	Blob           storage.BlobStore
	MaxUploadBytes int64
	CORSOrigins    string
}

// Server bundles dependencies and exposes the chi router.
type Server struct {
	deps Deps
}

// NewRouter builds the chi router with all routes wired.
func NewRouter(deps Deps) http.Handler {
	s := &Server{deps: deps}

	r := chi.NewRouter()
	r.Use(middleware.RequestID)
	r.Use(middleware.RealIP)
	r.Use(middleware.Recoverer)
	r.Use(corsMiddleware(deps.CORSOrigins))

	r.Get("/healthz", s.handleHealthz)

	r.Route("/v1", func(r chi.Router) {
		r.Post("/auth/login", s.handleLogin)
		r.Post("/auth/refresh", s.handleRefresh)

		r.Group(func(r chi.Router) {
			r.Use(jwtAuth(deps.JWT))
			r.Get("/tickets", s.handleListTickets)
			r.Get("/tickets/{id}", s.handleGetTicket)
			r.Patch("/tickets/{id}", s.handlePatchTicket)
			r.Post("/tickets/{id}/comments", s.handleAddComment)

			// Sprint 2: photos + materials (live in the BFF, linked by ticket_id).
			r.Post("/tickets/{id}/photos", s.handleUploadPhoto)
			r.Get("/tickets/{id}/photos", s.handleListPhotos)
			r.Get("/photos/{photoId}", s.handleGetPhoto)
			r.Post("/tickets/{id}/materials", s.handleAddMaterial)
			r.Get("/tickets/{id}/materials", s.handleListMaterials)

			// Sprint 3: jornada + geolocation (geo only with an open jornada).
			r.Post("/jornada/open", s.handleOpenJornada)
			r.Get("/jornada/current", s.handleCurrentJornada)
			r.Post("/jornada/{id}/close", s.handleCloseJornada)
			r.Post("/jornada/{id}/locations", s.handlePostLocations)
		})
	})

	return r
}

func (s *Server) handleHealthz(w http.ResponseWriter, _ *http.Request) {
	writeJSON(w, http.StatusOK, map[string]string{"status": "ok"})
}
