package main

import (
	"context"
	"flag"
	"log"
	"os"
	"time"

	"github.com/aws/aws-sdk-go-v2/config"
	"github.com/aws/aws-sdk-go-v2/service/dynamodb"

	"warmroute/backend/internal/repository"
	"warmroute/backend/internal/seed"
)

func main() {
	var subjects seed.Subjects
	scope := flag.String("scope", os.Getenv("PILOT_SCOPE"), "isolated orgId#workspaceId")
	flag.StringVar(&subjects.Coordinator, "coordinator", "", "approved coordinator's Cognito subject")
	flag.StringVar(&subjects.Volunteer, "volunteer-a", "", "approved first volunteer's Cognito subject")
	flag.StringVar(&subjects.SecondVolunteer, "volunteer-b", "", "approved second volunteer's Cognito subject")
	flag.StringVar(&subjects.ShelterManager, "shelter-manager", "", "approved shelter manager's Cognito subject")
	flag.Parse()

	tables, err := repository.TablesFromEnv()
	if err != nil {
		log.Fatal(err)
	}
	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()
	cfg, err := config.LoadDefaultConfig(ctx)
	if err != nil {
		log.Fatal(err)
	}
	store := repository.NewDynamo(dynamodb.NewFromConfig(cfg), tables)
	if err := seed.Pilot(ctx, store, *scope, subjects); err != nil {
		log.Fatalf("seed transaction failed: %v", err)
	}
	log.Print("Created simulated pilot workspace with 50 blankets.")
}
