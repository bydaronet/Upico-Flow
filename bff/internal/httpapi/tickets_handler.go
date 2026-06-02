package httpapi

import (
	"encoding/json"
	"errors"
	"net/http"
	"net/url"
	"strconv"

	"github.com/bydaronet/upico-flow/bff/internal/upico"
)

// v4Ticket is the snake_case shape v4 returns for a ticket.
type v4Ticket struct {
	ID            string `json:"id"`
	Title         string `json:"title"`
	Description   string `json:"description"`
	Status        string `json:"status"`
	Category      string `json:"category"`
	Priority      string `json:"priority"`
	AssignedTo    string `json:"assigned_to"`
	CustomerID    string `json:"customer_id"`
	CustomerName  string `json:"customer_name"`
	ServiceID     string `json:"service_id"`
	ScheduledDate string `json:"scheduled_date"`
	ResolvedAt    string `json:"resolved_at"`
	CreatedAt     string `json:"created_at"`
}

// v4TicketsEnvelope is the response shape v4 returns for the list endpoint
// (confirmed, docs/UPICO_V4_V5_CONTRATO_REAL.md §2.2): the array is under
// "tickets" with total/page/limit siblings.
type v4TicketsEnvelope struct {
	Tickets []v4Ticket `json:"tickets"`
	Page    int        `json:"page"`
	Limit   int        `json:"limit"`
	Total   int        `json:"total"`
}

// ticketDTO is the camelCase shape returned to the app (per API_CONTRACT.md).
type ticketDTO struct {
	ID            string `json:"id"`
	Title         string `json:"title"`
	Status        string `json:"status"`
	Category      string `json:"category"`
	Priority      string `json:"priority"`
	CustomerID    string `json:"customerId"`
	CustomerName  string `json:"customerName"`
	ScheduledDate string `json:"scheduledDate"`
	AssignedTo    string `json:"assignedTo"`
	CreatedAt     string `json:"createdAt"`
}

type ticketsResponse struct {
	Items []ticketDTO `json:"items"`
	Page  int         `json:"page"`
	Limit int         `json:"limit"`
	Total int         `json:"total"`
}

// ticketParamMap maps the app-facing (camelCase) query param to v4's expected
// param name. v4 uses snake_case for assigned_to/customer_id; the rest are the
// same single word. (docs/UPICO_V4_V5_CONTRATO_REAL.md §2.1)
var ticketParamMap = map[string]string{
	"status":     "status",
	"category":   "category",
	"priority":   "priority",
	"customerId": "customer_id",
	"search":     "search",
	"page":       "page",
	"limit":      "limit",
}

func (s *Server) handleListTickets(w http.ResponseWriter, r *http.Request) {
	ctx := r.Context()
	userID := userIDFromCtx(ctx)

	// Resolve the technician's v4 user id for assignedTo.
	u, err := s.deps.Store.Users.GetByID(ctx, userID)
	if err != nil {
		writeError(w, http.StatusUnauthorized, "unauthorized", "unknown user")
		return
	}

	// Build the v4 query: always assigned_to=<v4_user_id> + mapped passthrough.
	q := url.Values{}
	q.Set("assigned_to", u.V4UserID)
	for appKey, v4Key := range ticketParamMap {
		if v := r.URL.Query().Get(appKey); v != "" {
			q.Set(v4Key, v)
		}
	}

	resp, err := s.deps.Upico.Do(ctx, userID, http.MethodGet, "/api/v1/tickets", q.Encode(), nil)
	if err != nil {
		switch {
		case errors.Is(err, upico.ErrUnauthorized):
			// Re-login failed -> the app should re-auth.
			writeError(w, http.StatusUnauthorized, "unauthorized", "could not authenticate with UPICO v4")
		default:
			writeError(w, http.StatusBadGateway, "upstream_unavailable", "UPICO v4 is unreachable")
		}
		return
	}

	body, err := resp.Bytes()
	if err != nil {
		writeError(w, http.StatusBadGateway, "upstream_unavailable", "could not read UPICO v4 response")
		return
	}
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		writeError(w, http.StatusBadGateway, "upstream_unavailable", "UPICO v4 returned an error")
		return
	}

	var env v4TicketsEnvelope
	if err := json.Unmarshal(body, &env); err != nil {
		writeError(w, http.StatusBadGateway, "upstream_unavailable", "could not parse UPICO v4 response")
		return
	}

	items := make([]ticketDTO, 0, len(env.Tickets))
	for _, t := range env.Tickets {
		items = append(items, ticketDTO{
			ID:            t.ID,
			Title:         t.Title,
			Status:        t.Status,
			Category:      t.Category,
			Priority:      t.Priority,
			CustomerID:    t.CustomerID,
			CustomerName:  t.CustomerName,
			ScheduledDate: t.ScheduledDate,
			AssignedTo:    t.AssignedTo,
			CreatedAt:     t.CreatedAt,
		})
	}

	page := env.Page
	if page == 0 {
		page = queryInt(r, "page", 1)
	}
	limit := env.Limit
	if limit == 0 {
		limit = queryInt(r, "limit", 20)
	}
	total := env.Total
	if total == 0 {
		total = len(items)
	}

	writeJSON(w, http.StatusOK, ticketsResponse{
		Items: items,
		Page:  page,
		Limit: limit,
		Total: total,
	})
}

func queryInt(r *http.Request, key string, def int) int {
	if v := r.URL.Query().Get(key); v != "" {
		if n, err := strconv.Atoi(v); err == nil {
			return n
		}
	}
	return def
}
