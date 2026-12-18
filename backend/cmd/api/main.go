package main

import (
	"context"
	"log"
	"log/slog"
	"os"
	"strings"

	"github.com/aws/aws-lambda-go/lambda"
	"github.com/aws/aws-sdk-go-v2/config"
	"github.com/aws/aws-sdk-go-v2/service/dynamodb"

	"warmroute/backend/internal/access"
	"warmroute/backend/internal/auth"
	"warmroute/backend/internal/browse"
	"warmroute/backend/internal/catalog"
	"warmroute/backend/internal/custody"
	"warmroute/backend/internal/lab"
	"warmroute/backend/internal/reconcile"
	"warmroute/backend/internal/repository"
	"warmroute/backend/internal/service"
	"warmroute/backend/internal/transport"
)

func main() {
	slog.SetDefault(slog.New(slog.NewJSONHandler(os.Stdout, nil)))
	scope := os.Getenv("PILOT_SCOPE")
	_, workspace, _ := strings.Cut(scope, "#")
	if !auth.ValidScope(scope) || strings.HasPrefix(workspace, "lab_") {
		log.Fatal("PILOT_SCOPE must be orgId#workspaceId and must not use the reserved lab_ workspace prefix")
	}
	tables, err := repository.TablesFromEnv()
	if err != nil {
		log.Fatal(err)
	}
	cfg, err := config.LoadDefaultConfig(context.Background())
	if err != nil {
		log.Fatal(err)
	}
	store := repository.NewDynamo(dynamodb.NewFromConfig(cfg), tables)
	engine := reconcile.Engine{Store: store, Query: store}
	custodyService := custody.Service{Store: store}
	catalogService := catalog.Writes{Store: store}
	api := transport.API{
		Membership:   auth.Membership{Store: store, Scope: scope},
		Access:       access.Service{Store: store, Query: store, Scope: scope},
		Reservations: service.Reservations{Store: store},
		Browse:       browse.Reads{Store: store, Query: store},
		Catalog:      catalogService,
		Reassigner:   engine,
		Repair:       transport.Repair{Store: store, Engine: engine},
		Custody:      custodyService,
		Lab:          lab.Service{Store: store, Query: store, Custody: custodyService, Catalog: catalogService},
	}
	lambda.Start(api.Handle)
}
