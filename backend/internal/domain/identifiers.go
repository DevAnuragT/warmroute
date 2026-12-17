package domain

import "regexp"

var recordIDPattern = regexp.MustCompile(`^[a-zA-Z0-9_.-]{1,128}$`)
var uuidPattern = regexp.MustCompile(`(?i)^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$`)

func ValidID(id string) bool { return recordIDPattern.MatchString(id) }

func ValidRequestID(id string) bool { return uuidPattern.MatchString(id) }
