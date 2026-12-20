package repository

import (
	"context"
	"errors"
)

type Table string

const (
	Users            Table = "Users"
	CollectionPoints Table = "CollectionPoints"
	Shelters         Table = "Shelters"
	Batches          Table = "Batches"
	Bundles          Table = "Bundles"
	Demands          Table = "Demands"
	Missions         Table = "Missions"
	Commitments      Table = "Commitments"
	Receipts         Table = "Receipts"
	InventoryEvents  Table = "InventoryEvents"
	Idempotency      Table = "Idempotency"
)

var Tables = []Table{
	Users, CollectionPoints, Shelters, Batches, Bundles, Demands,
	Missions, Commitments, Receipts, InventoryEvents, Idempotency,
}

type Key struct {
	Table Table
	PK    string
	SK    string
}

type Action string

const (
	Create  Action = "Create"
	Replace Action = "Replace"
	Check   Action = "Check"
	Delete  Action = "Delete"
)

type Write struct {
	Key                         Key
	Action                      Action
	Value                       any   // required for Create and Replace
	Version                     int64 // previous record version for Replace, Check and Delete
	RequireUnexpiredReservation bool
	GuardRole                   string // optional membership role and active-status precondition for Check
}

var (
	ErrNotFound   = errors.New("record not found")
	ErrConflict   = errors.New("transaction condition failed")
	ErrContention = errors.New("transaction contention")
)

type Store interface {
	Get(ctx context.Context, key Key, dest any) error
	Transact(ctx context.Context, writes []Write) error
}
