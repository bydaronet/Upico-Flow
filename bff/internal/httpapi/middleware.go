package httpapi

import (
	"context"
	"net/http"
	"strings"

	"github.com/bydaronet/upico-flow/bff/internal/auth"
)

type ctxKey string

const (
	ctxKeyUserID ctxKey = "userID"
	ctxKeyTenant ctxKey = "tenant"
)

// jwtAuth validates the Bearer access token and stores userId + tenant in the
// request context. Missing/invalid tokens yield 401 unauthorized.
func jwtAuth(jwtMgr *auth.JWTManager) func(http.Handler) http.Handler {
	return func(next http.Handler) http.Handler {
		return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			h := r.Header.Get("Authorization")
			const prefix = "Bearer "
			if len(h) <= len(prefix) || !strings.EqualFold(h[:len(prefix)], prefix) {
				writeError(w, http.StatusUnauthorized, "unauthorized", "missing or malformed Authorization header")
				return
			}
			token := strings.TrimSpace(h[len(prefix):])
			claims, err := jwtMgr.Verify(token)
			if err != nil {
				writeError(w, http.StatusUnauthorized, "unauthorized", "invalid or expired access token")
				return
			}
			ctx := context.WithValue(r.Context(), ctxKeyUserID, claims.Subject)
			ctx = context.WithValue(ctx, ctxKeyTenant, claims.Tenant)
			next.ServeHTTP(w, r.WithContext(ctx))
		})
	}
}

// userIDFromCtx returns the authenticated user id (set by jwtAuth).
func userIDFromCtx(ctx context.Context) string {
	v, _ := ctx.Value(ctxKeyUserID).(string)
	return v
}

// tenantFromCtx returns the authenticated tenant (set by jwtAuth).
func tenantFromCtx(ctx context.Context) string {
	v, _ := ctx.Value(ctxKeyTenant).(string)
	return v
}
