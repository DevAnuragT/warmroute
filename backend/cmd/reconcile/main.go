package main

import (
	"context"
	"log"
	"log/slog"
	"os"

	"github.com/aws/aws-lambda-go/lambda"
	"github.com/aws/aws-sdk-go-v2/config"
	"github.com/aws/aws-sdk-go-v2/service/dynamodb"

	"warmroute/backend/internal/reconcile"
	"warmroute/backend/internal/repository"
	"warmroute/backend/internal/transport"
)

func main() {
	slog.SetDefault(slog.New(slog.NewJSONHandler(os.Stdout, nil)))
	tables, err := repository.TablesFromEnv()
	if err != nil {
		log.Fatal(err)
	}
	cfg, err := config.LoadDefaultConfig(context.Background())
	if err != nil {
		log.Fatal(err)
	}
	store := repository.NewDynamo(dynamodb.NewFromConfig(cfg), tables)
	handler := transport.DemandStream{Engine: reconcile.Engine{Store: store, Query: store}}
	lambda.Start(handler.Handle)
}
