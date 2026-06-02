package httpapi

import (
	"encoding/json"
	"errors"
	"net/http"
	"strings"

	"github.com/bydaronet/upico-flow/bff/internal/auth"
	"github.com/bydaronet/upico-flow/bff/internal/store"
	"github.com/bydaronet/upico-flow/bff/internal/upico"
)

type loginRequest struct {
	Email    string `json:"email"`
	Password string `json:"password"`
	TenantID string `json:"tenantId"`
}

type userDTO struct {
	ID       string `json:"id"`
	Name     string `json:"name"`
	Email    string `json:"email"`
	TenantID string `json:"tenantId"`
}

type loginResponse struct {
	TokenType    string  `json:"tokenType"`
	AccessToken  string  `json:"accessToken"`
	RefreshToken string  `json:"refreshToken"`
	ExpiresIn    int     `json:"expiresIn"`
	User         userDTO `json:"user"`
}

func (s *Server) handleLogin(w http.ResponseWriter, r *http.Request) {
	var req loginRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeError(w, http.StatusBadRequest, "invalid_request", "malformed JSON body")
		return
	}
	req.Email = strings.TrimSpace(req.Email)
	req.TenantID = strings.TrimSpace(req.TenantID)
	if req.Email == "" || req.Password == "" || req.TenantID == "" {
		writeError(w, http.StatusBadRequest, "invalid_request", "email, password and tenantId are required")
		return
	}

	ctx := r.Context()

	// 1) Log in to v4 to obtain the cookie + the technician's v4 profile.
	res, err := s.deps.Upico.Login(ctx, req.TenantID, req.Email, req.Password)
	if err != nil {
		switch {
		case errors.Is(err, upico.ErrUnauthorized):
			writeError(w, http.StatusUnauthorized, "invalid_credentials", "invalid email or password")
		case errors.Is(err, upico.ErrUpstreamUnavailable):
			writeError(w, http.StatusBadGateway, "upstream_unavailable", "UPICO v4 is unreachable")
		default:
			writeError(w, http.StatusBadGateway, "upstream_unavailable", "unexpected error contacting UPICO v4")
		}
		return
	}

	// 2) Encrypt the v4 password and upsert the user.
	enc, nonce, err := s.deps.Cipher.Encrypt([]byte(req.Password))
	if err != nil {
		writeError(w, http.StatusInternalServerError, "internal_error", "could not secure credentials")
		return
	}

	name := res.Name
	email := res.Email
	if email == "" {
		email = req.Email
	}

	u, err := s.deps.Store.Users.Upsert(ctx, &store.User{
		TenantID:        req.TenantID,
		V4UserID:        res.V4UserID,
		Email:           email,
		Name:            name,
		V4PasswordEnc:   enc,
		V4PasswordNonce: nonce,
	})
	if err != nil {
		writeError(w, http.StatusInternalServerError, "internal_error", "could not persist user")
		return
	}

	// 3) Persist the v4 session cookie.
	if err := s.deps.Store.V4Sessions.Upsert(ctx, &store.V4Session{
		UserID:        u.ID,
		TenantID:      req.TenantID,
		SessionCookie: res.Cookie,
		ExpiresAt:     res.ExpiresAt,
	}); err != nil {
		writeError(w, http.StatusInternalServerError, "internal_error", "could not persist session")
		return
	}

	// 4) Issue access JWT + refresh token.
	accessToken, ttl, err := s.deps.JWT.Issue(u.ID, req.TenantID)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "internal_error", "could not issue access token")
		return
	}
	refreshToken, err := s.deps.Refresh.Issue(ctx, u.ID)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "internal_error", "could not issue refresh token")
		return
	}

	// 5) Respond. The user.id returned to the app is the v4 user id (used as
	// assignedTo); the BFF's internal uuid stays in the JWT subject.
	writeJSON(w, http.StatusOK, loginResponse{
		TokenType:    "Bearer",
		AccessToken:  accessToken,
		RefreshToken: refreshToken,
		ExpiresIn:    int(ttl.Seconds()),
		User: userDTO{
			ID:       res.V4UserID,
			Name:     name,
			Email:    email,
			TenantID: req.TenantID,
		},
	})
}

type refreshRequest struct {
	RefreshToken string `json:"refreshToken"`
}

type refreshResponse struct {
	TokenType    string `json:"tokenType"`
	AccessToken  string `json:"accessToken"`
	RefreshToken string `json:"refreshToken"`
	ExpiresIn    int    `json:"expiresIn"`
}

func (s *Server) handleRefresh(w http.ResponseWriter, r *http.Request) {
	var req refreshRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeError(w, http.StatusBadRequest, "invalid_request", "malformed JSON body")
		return
	}
	if strings.TrimSpace(req.RefreshToken) == "" {
		writeError(w, http.StatusBadRequest, "invalid_request", "refreshToken is required")
		return
	}

	ctx := r.Context()
	userID, newRefresh, err := s.deps.Refresh.Rotate(ctx, req.RefreshToken)
	if err != nil {
		if errors.Is(err, auth.ErrInvalidRefresh) {
			writeError(w, http.StatusUnauthorized, "invalid_refresh", "refresh token is invalid, expired, or revoked")
			return
		}
		writeError(w, http.StatusInternalServerError, "internal_error", "could not rotate refresh token")
		return
	}

	// We need the tenant for the new access token; load it from the user.
	u, err := s.deps.Store.Users.GetByID(ctx, userID)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "internal_error", "could not load user")
		return
	}

	accessToken, ttl, err := s.deps.JWT.Issue(userID, u.TenantID)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "internal_error", "could not issue access token")
		return
	}

	writeJSON(w, http.StatusOK, refreshResponse{
		TokenType:    "Bearer",
		AccessToken:  accessToken,
		RefreshToken: newRefresh,
		ExpiresIn:    int(ttl.Seconds()),
	})
}
