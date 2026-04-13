package db

import _ "embed"

// Schema contains the PostgreSQL schema for local bootstrap and migrations.
//
//go:embed schema.sql
var Schema string
