package repository

import (
	"context"

	"github.com/aws/aws-sdk-go-v2/aws"
	"github.com/aws/aws-sdk-go-v2/feature/dynamodb/attributevalue"
	"github.com/aws/aws-sdk-go-v2/service/dynamodb"
	"github.com/aws/aws-sdk-go-v2/service/dynamodb/types"
)

// Queryer reads one base partition page. A nonempty continuation is an sk
// from that partition. The HTTP layer owns cursor encoding and bindings.
type Queryer interface {
	QueryPage(ctx context.Context, table Table, partition, continuation string, limit int32, dest any) (string, error)
}

func (d *Dynamo) QueryPage(ctx context.Context, table Table, partition, continuation string, limit int32, dest any) (string, error) {
	return d.queryPage(ctx, table, partition, continuation, limit, true, dest)
}

type LatestQueryer interface {
	QueryLatest(ctx context.Context, table Table, partition, continuation string, limit int32, dest any) (string, error)
}

func (d *Dynamo) QueryLatest(ctx context.Context, table Table, partition, continuation string, limit int32, dest any) (string, error) {
	return d.queryPage(ctx, table, partition, continuation, limit, false, dest)
}

func (d *Dynamo) queryPage(ctx context.Context, table Table, partition, continuation string, limit int32, ascending bool, dest any) (string, error) {
	key := Key{Table: table, PK: partition, SK: "query"}
	name, err := d.tableName(key)
	if err != nil {
		return "", err
	}
	query := &dynamodb.QueryInput{
		TableName: &name, ConsistentRead: aws.Bool(true), Limit: &limit, ScanIndexForward: &ascending,
		KeyConditionExpression:    aws.String("pk = :partition"),
		ExpressionAttributeValues: map[string]types.AttributeValue{":partition": &types.AttributeValueMemberS{Value: partition}},
	}
	if continuation != "" {
		key.SK = continuation
		query.ExclusiveStartKey = dynamoKey(key)
	}
	result, err := d.client.Query(ctx, query)
	if err != nil {
		return "", err
	}
	if err := attributevalue.UnmarshalListOfMapsWithOptions(result.Items, dest, func(o *attributevalue.DecoderOptions) {
		o.TagKey = "json"
	}); err != nil {
		return "", err
	}
	next, _ := result.LastEvaluatedKey["sk"].(*types.AttributeValueMemberS)
	if next != nil {
		return next.Value, nil
	}
	return "", nil
}
