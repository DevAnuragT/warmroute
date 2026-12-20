package repository

import (
	"context"
	"errors"
	"fmt"
	"os"
	"strconv"
	"strings"
	"time"

	"warmroute/backend/internal/domain"

	"github.com/aws/aws-sdk-go-v2/feature/dynamodb/attributevalue"
	"github.com/aws/aws-sdk-go-v2/service/dynamodb"
	"github.com/aws/aws-sdk-go-v2/service/dynamodb/types"
)

type Dynamo struct {
	client *dynamodb.Client
	tables map[Table]string
}

func NewDynamo(client *dynamodb.Client, tables map[Table]string) *Dynamo {
	return &Dynamo{client: client, tables: tables}
}

func TablesFromEnv() (map[Table]string, error) {
	tables := make(map[Table]string, len(Tables))
	for _, table := range Tables {
		variable := "TABLE_" + strings.ToUpper(string(table))
		tables[table] = os.Getenv(variable)
		if tables[table] == "" {
			return nil, fmt.Errorf("missing %s", variable)
		}
	}
	return tables, nil
}

func (d *Dynamo) Get(ctx context.Context, key Key, dest any) error {
	table, err := d.tableName(key)
	if err != nil {
		return err
	}
	consistent := true
	result, err := d.client.GetItem(ctx, &dynamodb.GetItemInput{
		TableName: &table, Key: dynamoKey(key), ConsistentRead: &consistent,
	})
	if err != nil {
		return err
	}
	if len(result.Item) == 0 {
		return ErrNotFound
	}
	return attributevalue.UnmarshalMapWithOptions(result.Item, dest, func(o *attributevalue.DecoderOptions) {
		o.TagKey = "json"
	})
}

func (d *Dynamo) Transact(ctx context.Context, writes []Write) error {
	items := make([]types.TransactWriteItem, 0, len(writes))
	for _, write := range writes {
		item, err := d.transactionItem(write)
		if err != nil {
			return err
		}
		items = append(items, item)
	}
	_, err := d.client.TransactWriteItems(ctx, &dynamodb.TransactWriteItemsInput{TransactItems: items})
	return transactionError(err)
}

func transactionError(err error) error {
	var conflict *types.TransactionConflictException
	if errors.As(err, &conflict) {
		return ErrContention
	}
	var cancelled *types.TransactionCanceledException
	if !errors.As(err, &cancelled) {
		return err
	}
	if len(cancelled.CancellationReasons) == 0 {
		// Some responses omit per-item reasons. A fresh domain read can
		// still resolve a stale precondition; retries remain bounded.
		return ErrContention
	}
	var conditionFailed, contended bool
	for _, reason := range cancelled.CancellationReasons {
		if reason.Code == nil {
			continue
		}
		switch *reason.Code {
		case "None":
		case "ConditionalCheckFailed":
			conditionFailed = true
		case "TransactionConflict":
			contended = true
		default:
			return err
		}
	}
	if conditionFailed {
		return ErrConflict
	}
	if contended {
		return ErrContention
	}
	return err
}

func (d *Dynamo) transactionItem(w Write) (types.TransactWriteItem, error) {
	table, err := d.tableName(w.Key)
	if err != nil {
		return types.TransactWriteItem{}, err
	}
	key := dynamoKey(w.Key)
	condition := "#v = :version"
	names := map[string]string{"#v": "version"}
	values := map[string]types.AttributeValue{
		":version": &types.AttributeValueMemberN{Value: strconv.FormatInt(w.Version, 10)},
	}
	switch w.Action {
	case Create, Replace:
		item, err := attributevalue.MarshalMapWithOptions(w.Value, func(o *attributevalue.EncoderOptions) {
			o.TagKey = "json"
		})
		if err != nil {
			return types.TransactWriteItem{}, err
		}
		if len(item) == 0 {
			return types.TransactWriteItem{}, errors.New("write record is empty")
		}
		item["pk"], item["sk"] = key["pk"], key["sk"]
		if w.RequireUnexpiredReservation {
			// Re-sample server time after the optimistic reads, at transaction construction.
			condition += " AND #status = :reserved AND #expiry > :cutoff"
			names["#status"], names["#expiry"] = "status", "expiresAt"
			values[":reserved"] = &types.AttributeValueMemberS{Value: domain.Reserved}
			values[":cutoff"] = &types.AttributeValueMemberS{Value: domain.SortTime(time.Now())}
		}
		if w.Action == Create {
			condition, names, values = "attribute_not_exists(pk)", nil, nil
		}
		return types.TransactWriteItem{Put: &types.Put{
			TableName: &table, Item: item, ConditionExpression: &condition,
			ExpressionAttributeNames: names, ExpressionAttributeValues: values,
		}}, nil
	case Check:
		if w.GuardRole != "" {
			condition += " AND #active = :active AND #role = :role AND #sub = :sub AND #user = :sub"
			names["#active"], names["#role"], names["#sub"], names["#user"] = "active", "role", "cognitoSub", "userId"
			values[":active"] = &types.AttributeValueMemberBOOL{Value: true}
			values[":role"] = &types.AttributeValueMemberS{Value: w.GuardRole}
			values[":sub"] = &types.AttributeValueMemberS{Value: w.Key.SK}
		}
		return types.TransactWriteItem{ConditionCheck: &types.ConditionCheck{
			TableName: &table, Key: key, ConditionExpression: &condition,
			ExpressionAttributeNames: names, ExpressionAttributeValues: values,
		}}, nil
	case Delete:
		return types.TransactWriteItem{Delete: &types.Delete{
			TableName: &table, Key: key, ConditionExpression: &condition,
			ExpressionAttributeNames: names, ExpressionAttributeValues: values,
		}}, nil
	default:
		return types.TransactWriteItem{}, fmt.Errorf("unsupported transaction action %q", w.Action)
	}
}

func (d *Dynamo) tableName(k Key) (string, error) {
	table := d.tables[k.Table]
	if table == "" || k.PK == "" || k.SK == "" {
		return "", fmt.Errorf("invalid repository key for %s", k.Table)
	}
	return table, nil
}

func dynamoKey(key Key) map[string]types.AttributeValue {
	return map[string]types.AttributeValue{
		"pk": &types.AttributeValueMemberS{Value: key.PK},
		"sk": &types.AttributeValueMemberS{Value: key.SK},
	}
}
