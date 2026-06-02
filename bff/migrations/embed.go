// Package migrations embeds the SQL migration files so they ship inside the
// binary (no filesystem dependency at runtime). The store's migration runner
// reads FS and applies anything not yet recorded in schema_migrations.
package migrations

import "embed"

// FS holds all *.sql migrations, applied in lexical (version) order.
//
//go:embed *.sql
var FS embed.FS
