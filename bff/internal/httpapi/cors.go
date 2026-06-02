package httpapi

import (
	"net/http"
	"strings"
)

// corsMiddleware adds CORS headers so a browser-based client (Flutter Web) can
// call the BFF from a different origin, and answers preflight OPTIONS requests.
//
// allowedOrigins is a comma-separated list, or "*" for any. We don't use cookies
// (auth is a Bearer header), so wildcard origin is safe — no credentials mode.
func corsMiddleware(allowedOrigins string) func(http.Handler) http.Handler {
	allowAny := strings.TrimSpace(allowedOrigins) == "*" || allowedOrigins == ""
	allowed := map[string]bool{}
	if !allowAny {
		for _, o := range strings.Split(allowedOrigins, ",") {
			if o = strings.TrimSpace(o); o != "" {
				allowed[o] = true
			}
		}
	}

	return func(next http.Handler) http.Handler {
		return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			origin := r.Header.Get("Origin")
			if origin != "" && (allowAny || allowed[origin]) {
				w.Header().Set("Access-Control-Allow-Origin", origin)
				w.Header().Set("Vary", "Origin")
				w.Header().Set("Access-Control-Allow-Methods", "GET, POST, PATCH, DELETE, OPTIONS")
				w.Header().Set("Access-Control-Allow-Headers", "Authorization, Content-Type, Idempotency-Key")
				w.Header().Set("Access-Control-Expose-Headers", "Idempotent-Replayed")
				w.Header().Set("Access-Control-Max-Age", "600")
			}
			// Short-circuit the preflight: no body, just the headers above.
			if r.Method == http.MethodOptions {
				w.WriteHeader(http.StatusNoContent)
				return
			}
			next.ServeHTTP(w, r)
		})
	}
}
