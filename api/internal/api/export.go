package api

import (
	"net/http"

	"chat-api/internal/store"

	"github.com/google/uuid"
)

// Exported for the tests in internal/test/api, which live in a separate package.

const (
	CodeInvalidRequest = codeInvalidRequest
	CodeInvalidCursor  = codeInvalidCursor
)

func ParseUUIDv7(s string) (uuid.UUID, error) { return parseUUIDv7(s) }

func ParsePage(r *http.Request, allowAfter bool) (store.Page, error) {
	return parsePage(r, allowAfter)
}

func CheckText(field, s string, min, max int, allowNewlines bool) error {
	return checkText(field, s, min, max, allowNewlines)
}

// ToHTTP maps an error to (status, code, message) as the handlers would.
func ToHTTP(err error) (int, string, string) { return toHTTP(err) }
