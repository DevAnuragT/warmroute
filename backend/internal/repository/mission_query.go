package repository

import (
	"context"
	"errors"
	"slices"
	"time"

	"github.com/aws/aws-sdk-go-v2/aws"
	"github.com/aws/aws-sdk-go-v2/feature/dynamodb/attributevalue"
	"github.com/aws/aws-sdk-go-v2/service/dynamodb"
	"github.com/aws/aws-sdk-go-v2/service/dynamodb/types"

	"warmroute/backend/internal/domain"
)

// MissionIndex returns candidates only. Both GSIs are eventually consistent.
// The exclusive sort key includes the mission ID, so equal timestamps are safe.
type MissionIndex interface {
	MissionCandidates(ctx context.Context, scope, volunteer, status, before string, limit int32) ([]domain.Mission, string, error)
}

func (d *Dynamo) MissionCandidates(ctx context.Context, scope, volunteer, status, before string, limit int32) ([]domain.Mission, string, error) {
	table, err := d.tableName(Key{Table: Missions, PK: scope, SK: "query"})
	if err != nil {
		return nil, "", err
	}
	index, pk, sk, partition := "ByStatus", "byStatusPk", "byStatusSk", scope+"#"+status
	if volunteer != "" {
		index, pk, sk, partition = "ByVolunteer", "byVolunteerPk", "byVolunteerSk", scope+"#"+volunteer
	}
	expr := "#pk = :pk"
	values := map[string]types.AttributeValue{":pk": &types.AttributeValueMemberS{Value: partition}}
	names := map[string]string{"#pk": pk}
	if before != "" {
		expr += " AND #sk < :before"
		names["#sk"] = sk
		values[":before"] = &types.AttributeValueMemberS{Value: before}
	}
	out, err := d.client.Query(ctx, &dynamodb.QueryInput{
		TableName: &table, IndexName: &index, KeyConditionExpression: &expr,
		ExpressionAttributeNames: names, ExpressionAttributeValues: values,
		ScanIndexForward: aws.Bool(false), Limit: &limit,
	})
	if err != nil {
		return nil, "", err
	}
	var missions []domain.Mission
	if err := attributevalue.UnmarshalListOfMapsWithOptions(out.Items, &missions, func(o *attributevalue.DecoderOptions) { o.TagKey = "json" }); err != nil {
		return nil, "", err
	}
	if last, ok := out.LastEvaluatedKey[sk].(*types.AttributeValueMemberS); ok {
		return missions, last.Value, nil
	}
	return missions, "", nil
}

type missionBatchReader interface {
	readMissionBatch(context.Context, string, []string, map[string]domain.Mission) error
}

// ReadMissions reads authoritative rows, deduplicating IDs. Missing rows are
// omitted. Never return a partial result if DynamoDB leaves keys unprocessed.
func ReadMissions(ctx context.Context, store Store, scope string, ids []string) (map[string]domain.Mission, error) {
	result := make(map[string]domain.Mission, len(ids))
	ids = slices.Clone(ids)
	slices.Sort(ids)
	ids = slices.Compact(ids)
	if reader, ok := store.(missionBatchReader); ok {
		for group := range slices.Chunk(ids, 100) {
			if err := reader.readMissionBatch(ctx, scope, group, result); err != nil {
				return nil, err
			}
		}
		return result, nil
	}
	for _, id := range ids {
		var m domain.Mission
		err := store.Get(ctx, Key{Table: Missions, PK: scope, SK: id}, &m)
		if errors.Is(err, ErrNotFound) {
			continue
		}
		if err != nil {
			return nil, err
		}
		if m.MissionID != id {
			return nil, ErrConflict
		}
		result[id] = m
	}
	return result, nil
}

func (d *Dynamo) readMissionBatch(ctx context.Context, scope string, ids []string, result map[string]domain.Mission) error {
	table, err := d.tableName(Key{Table: Missions, PK: scope, SK: "batch"})
	if err != nil {
		return err
	}
	request := types.KeysAndAttributes{ConsistentRead: aws.Bool(true)}
	for _, id := range ids {
		request.Keys = append(request.Keys, dynamoKey(Key{Table: Missions, PK: scope, SK: id}))
	}
	for attempt := 0; attempt < 5; attempt++ {
		out, err := d.client.BatchGetItem(ctx, &dynamodb.BatchGetItemInput{RequestItems: map[string]types.KeysAndAttributes{table: request}})
		if err != nil {
			return err
		}
		for _, item := range out.Responses[table] {
			var m domain.Mission
			if err := attributevalue.UnmarshalMapWithOptions(item, &m, func(o *attributevalue.DecoderOptions) { o.TagKey = "json" }); err != nil {
				return err
			}
			if sk, ok := item["sk"].(*types.AttributeValueMemberS); !ok || sk.Value != m.MissionID {
				return ErrConflict
			}
			result[m.MissionID] = m
		}
		request = out.UnprocessedKeys[table]
		if len(request.Keys) == 0 {
			return nil
		}
		select {
		case <-ctx.Done():
			return ctx.Err()
		case <-time.After(10 * time.Millisecond << attempt):
		}
	}
	return ErrContention
}
