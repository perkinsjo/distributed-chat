package api_test

import (
	"net/http/httptest"
	"strings"
	"testing"

	"chat-api/internal/api"
)

func TestParseUUIDv7(t *testing.T) {
	cases := map[string]bool{
		"019a6b2e-4c1d-7f3a-9b8e-2d5c7a1f0e46":          true,  // spec example
		"550e8400-e29b-41d4-a716-446655440000":          false, // v4
		"not-a-uuid":                                    false,
		"019a6b2e4c1d7f3a9b8e2d5c7a1f0e46":              false, // no dashes
		"urn:uuid:019a6b2e-4c1d-7f3a-9b8e-2d5c7a1f0e46": false,
	}
	for in, ok := range cases {
		if _, err := api.ParseUUIDv7(in); (err == nil) != ok {
			t.Errorf("ParseUUIDv7(%q): err=%v, want ok=%v", in, err, ok)
		}
	}
}

func TestParsePage(t *testing.T) {
	v7 := "019a6b2e-4c1d-7f3a-9b8e-2d5c7a1f0e46"
	cases := []struct {
		query    string
		wantCode string // "" = success
		limit    int
	}{
		{"", "", 50},
		{"limit=1", "", 1},
		{"limit=100", "", 100},
		{"limit=0", api.CodeInvalidRequest, 0},
		{"limit=101", api.CodeInvalidRequest, 0},
		{"limit=abc", api.CodeInvalidRequest, 0},
		{"before=" + v7, "", 50},
		{"before=nope", api.CodeInvalidCursor, 0},
		{"before=" + v7 + "&after=" + v7, api.CodeInvalidCursor, 0},
		{"since=v1.1.42", "", 50},
		{"since=garbage", api.CodeInvalidCursor, 0},
		{"since=v1.1.42&before=" + v7, api.CodeInvalidCursor, 0},
		{"q=hello&before=" + v7, "", 50},
		{"q=" + strings.Repeat("a", 101), api.CodeInvalidRequest, 0},
		{"q=hello&since=v1.1.42", api.CodeInvalidRequest, 0},
	}
	for _, c := range cases {
		p, err := api.ParsePage(httptest.NewRequest("GET", "/x?"+c.query, nil), true)
		if c.wantCode == "" {
			if err != nil || p.Limit != c.limit {
				t.Errorf("%q: got limit=%d err=%v, want limit=%d", c.query, p.Limit, err, c.limit)
			}
			continue
		}
		if _, code, _ := api.ToHTTP(err); err == nil || code != c.wantCode {
			t.Errorf("%q: got err=%v, want code %s", c.query, err, c.wantCode)
		}
	}
}

func TestCheckText(t *testing.T) {
	if err := api.CheckText("body", strings.Repeat("é", 4000), 1, 4000, true); err != nil {
		t.Errorf("4000 multibyte chars should pass (limit counts characters): %v", err)
	}
	if err := api.CheckText("body", strings.Repeat("a", 4001), 1, 4000, true); err == nil {
		t.Error("4001 chars should fail")
	}
	if err := api.CheckText("body", "line1\nline2", 1, 4000, true); err != nil {
		t.Errorf("newline allowed in body: %v", err)
	}
	if err := api.CheckText("name", "a\x00b", 1, 100, false); err == nil {
		t.Error("NUL byte should fail")
	}
}
