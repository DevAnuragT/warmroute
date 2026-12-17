package repository

import (
	"context"
	"fmt"

	"github.com/aws/aws-sdk-go-v2/feature/dynamodb/attributevalue"
	"github.com/aws/aws-sdk-go-v2/service/dynamodb"
	"github.com/aws/aws-sdk-go-v2/service/dynamodb/types"
)

type Read struct {
	Key      Key
	Dest     any
	Optional bool
}

type Snapshotter interface {
	Snapshot(ctx context.Context, reads []Read) error
}

func (d *Dynamo) Snapshot(ctx context.Context, reads []Read) error {
	input := &dynamodb.TransactGetItemsInput{TransactItems: make([]types.TransactGetItem, 0, len(reads))}
	for _, read := range reads {
		table, err := d.tableName(read.Key)
		if err != nil {
			return err
		}
		input.TransactItems = append(input.TransactItems, types.TransactGetItem{Get: &types.Get{TableName: &table, Key: dynamoKey(read.Key)}})
	}
	result, err := d.client.TransactGetItems(ctx, input)
	if err != nil {
		return transactionError(err)
	}
	if len(result.Responses) != len(reads) {
		return fmt.Errorf("unexpected number of snapshot records")
	}
	for i, response := range result.Responses {
		if len(response.Item) == 0 {
			if reads[i].Optional {
				continue
			}
			return ErrNotFound
		}
		if err := attributevalue.UnmarshalMapWithOptions(response.Item, reads[i].Dest, func(o *attributevalue.DecoderOptions) {
			o.TagKey = "json"
		}); err != nil {
			return err
		}
	}
	return nil
}
