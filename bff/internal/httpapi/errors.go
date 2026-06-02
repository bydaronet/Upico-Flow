// Package httpapi contains the chi router, HTTP handlers, JWT middleware, and
// JSON helpers that make up the BFF's app-facing API (the /v1 surface).
package httpapi

import (
	"encoding/json"
	"net/http"
)

// errorBody is the JSON error envelope mandated by API_CONTRACT.md:
// {"error":{"code":"...","message":"..."}}.
type errorBody struct {
	Error errorDetail `json:"error"`
}

type errorDetail struct {
	Code    string `json:"code"`
	Message string `json:"message"`
}

// writeJSON serializes v as JSON with the given status code.
func writeJSON(w http.ResponseWriter, status int, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(v)
}

// writeError writes the standard error envelope.
func writeError(w http.ResponseWriter, status int, code, message string) {
	writeJSON(w, status, errorBody{Error: errorDetail{Code: code, Message: message}})
}
