package main

import (
	"bytes"
	"encoding/base64"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"testing"
	"time"
)

// Deliberately synthetic envelopes. The server never sees a master password.
func sampleBox(value byte) []byte {
	field := func(n int) string { return base64.StdEncoding.EncodeToString(bytes.Repeat([]byte{value}, n)) }
	buf, _ := json.Marshal(Box{"mimaji-1", field(16), field(12), field(64)})
	return buf
}

func testSession(t *testing.T) *http.Cookie {
	t.Helper()
	t.Setenv("DATA_DIR", t.TempDir())
	t.Setenv("MIMAJI_ACCESS", "")
	sessions = map[string]time.Time{}
	failures = nil
	initStore()
	r := httptest.NewRequest("POST", "/api/connect", bytes.NewBufferString(code))
	r.Header.Set("X-Mimaji", "1")
	w := httptest.NewRecorder()
	api(w, r)
	cookies := w.Result().Cookies()
	if w.Code != 204 || len(cookies) != 1 || !cookies[0].HttpOnly || !cookies[0].Secure || cookies[0].SameSite != http.SameSiteStrictMode {
		t.Fatal("session creation or cookie flags")
	}
	return cookies[0]
}

func requestVault(c *http.Cookie, method string, data []byte, match string) *httptest.ResponseRecorder {
	r := httptest.NewRequest(method, "/api/vault", bytes.NewReader(data))
	r.AddCookie(c)
	r.Header.Set("X-Mimaji", "1")
	if match == "*" || method == "GET" {
		r.Header.Set("If-None-Match", match)
	} else {
		r.Header.Set("If-Match", match)
	}
	w := httptest.NewRecorder()
	api(w, r)
	return w
}

func TestSessionLifecycle(t *testing.T) {
	c := testSession(t)
	if requestVault(c, "GET", nil, "").Code != 204 {
		t.Fatal("expected an empty store")
	}
	r := httptest.NewRequest("POST", "/api/logout", nil)
	r.AddCookie(c)
	r.Header.Set("X-Mimaji", "1")
	w := httptest.NewRecorder()
	api(w, r)
	if w.Code != 204 || requestVault(c, "GET", nil, "").Code != 401 {
		t.Fatal("logout must invalidate the previous session")
	}
}

func TestConcurrentEditing(t *testing.T) {
	c := testSession(t)
	first := sampleBox(1)
	if requestVault(c, "PUT", first, "*").Code != 204 || requestVault(c, "GET", nil, tag(first)).Code != 304 {
		t.Fatal("create and conditional fetch")
	}
	if requestVault(c, "PUT", []byte("{}"), tag(first)).Code != 400 || !bytes.Equal(requestVault(c, "GET", nil, "").Body.Bytes(), first) {
		t.Fatal("invalid write changed the store")
	}
	out := make(chan *httptest.ResponseRecorder, 2)
	for _, v := range []byte{2, 3} {
		go func(v byte) { out <- requestVault(c, "PUT", sampleBox(v), tag(first)) }(v)
	}
	a, b := <-out, <-out
	if a.Code == 412 {
		a, b = b, a
	}
	saved := requestVault(c, "GET", nil, "")
	if a.Code != 204 || b.Code != 412 || saved.Code != 200 || tag(saved.Body.Bytes()) != a.Header().Get("ETag") {
		t.Fatal("expected one successful edit and one conflict")
	}
}

func TestSnapshotRetentionAndRestart(t *testing.T) {
	c := testSession(t)
	match := "*"
	for i := byte(1); i <= 13; i++ {
		w := requestVault(c, "PUT", sampleBox(i), match)
		if w.Code != 204 {
			t.Fatalf("save %d: %d", i, w.Code)
		}
		match = w.Header().Get("ETag")
	}
	files, err := filepath.Glob(filepath.Join(dir, "previous-*.json"))
	if err != nil || len(files) != 10 {
		t.Fatalf("snapshot count %d", len(files))
	}
	for i, name := range files {
		b, err := os.ReadFile(name)
		if err != nil || !bytes.Equal(b, sampleBox(byte(i+3))) {
			t.Fatalf("snapshot %d", i)
		}
	}
	previous := code
	sessions = map[string]time.Time{}
	initStore()
	buf, err := os.ReadFile(filepath.Join(dir, "vault.json"))
	if err != nil || previous != code || !bytes.Equal(buf, sampleBox(13)) || requestVault(c, "GET", nil, "").Code != 401 {
		t.Fatal("unexpected restart state")
	}
}

type fakeTransport func(*http.Request) (*http.Response, error)

func (f fakeTransport) RoundTrip(r *http.Request) (*http.Response, error) { return f(r) }
func TestMailCode(t *testing.T) {
	c := testSession(t)
	t.Setenv("MIMAJI_MAIL_DOMAIN", "example.org")
	old := mailClient.Transport
	defer func() { mailClient.Transport = old }()
	status := 200
	calls := 0
	mailClient.Transport = fakeTransport(func(r *http.Request) (*http.Response, error) {
		calls++
		if r.URL.Host != "mail.example.org" || r.URL.Scheme != "https" || r.Header.Get("Cookie") != "" || (r.URL.Query().Get("e") != "a+b@sub.example.org" && r.URL.Query().Get("e") != "test@example.org") {
			t.Fatal("bad upstream")
		}
		if r.URL.Path == "/api/mail" && r.URL.Query().Get("id") != "a&b" {
			t.Fatal("id")
		}
		return &http.Response{StatusCode: status, Body: io.NopCloser(bytes.NewBufferString(`{"ok":true,"items":[]}`))}, nil
	})
	check := func(method, path string, auth bool, want int) {
		r := httptest.NewRequest(method, "/api/mailcode"+path, nil)
		r.Header.Set("X-Mimaji", "1")
		if auth {
			r.AddCookie(c)
		}
		w := httptest.NewRecorder()
		api(w, r)
		if w.Code != want {
			t.Fatalf("status %d want %d", w.Code, want)
		}
	}
	q := "?e=a%2Bb@sub.example.org"
	check("GET", q, false, 401)
	check("POST", q, true, 405)
	check("GET", "?e=a@badexample.org", true, 400)
	check("GET", "/detail"+q, true, 400)
	if calls != 0 {
		t.Fatal("unexpected upstream")
	}
	check("GET", q, true, 200)
	check("GET", "?e=test", true, 200)
	check("GET", "/detail"+q+"&id=a%26b", true, 200)
	status = 429
	check("GET", q, true, 429)
	status = 502
	check("GET", q, true, 502)
	t.Setenv("MIMAJI_MAIL_DOMAIN", "")
	check("GET", q, true, 503)
}

func TestInboxArchive(t *testing.T) {
	cookie := testSession(t)
	if err := inbox.load("example.org"); err != nil {
		t.Fatal(err)
	}
	defer func() { inbox = inboxState{} }()
	page := []letter{{ID: 1, To: "test@example.org", Text: "synthetic secret"}}
	if err := inbox.receive(page); err != nil {
		t.Fatal(err)
	}
	b, _ := os.ReadFile(filepath.Join(dir, inbox.filename(1)))
	if len(b) == 0 || bytes.Contains(b, []byte("synthetic secret")) {
		t.Fatal("plaintext")
	}
	if err := inbox.load("example.org"); err != nil {
		t.Fatal(err)
	}
	check := func(method, path string, auth bool, status int, detail bool) {
		r := httptest.NewRequest(method, "/api/inbox"+path, nil)
		r.Header.Set("X-Mimaji", "1")
		if auth {
			r.AddCookie(cookie)
		}
		w := httptest.NewRecorder()
		api(w, r)
		if w.Code != status || bytes.Contains(w.Body.Bytes(), []byte("synthetic secret")) != detail {
			t.Fatalf("inbox %d", w.Code)
		}
	}
	check("GET", "", false, 401, false)
	check("GET", "", true, 200, false)
	check("GET", "/detail?id=1", true, 200, true)
	check("GET", "/delete?id=1", true, 405, false)
	check("POST", "/delete?id=1", true, 200, false)
	if err := inbox.load("example.org"); err != nil {
		t.Fatal(err)
	}
	if err := inbox.receive(page); err != nil {
		t.Fatal(err)
	}
	check("GET", "/detail?id=1", true, 404, false)
}

func TestInboxFeed(t *testing.T) {
	testSession(t)
	var s inboxState
	if err := s.load("example.org"); err != nil {
		t.Fatal(err)
	}
	old := mailClient.Transport
	defer func() { mailClient.Transport = old }()
	mailClient.Transport = fakeTransport(func(r *http.Request) (*http.Response, error) {
		if r.URL.String() != "https://mail.example.org/api/mimaji-inbox?after=0" || r.Header.Get("Authorization") != "Bearer synthetic" {
			t.Fatal("feed")
		}
		return &http.Response{StatusCode: 200, Body: io.NopCloser(bytes.NewBufferString(`{"ok":true,"items":[{"id":1,"to":"first@example.org","text":"one"},{"id":2,"to":"second@sub.example.org","text":"two"}]}`))}, nil
	})
	if !s.syncMail("synthetic") || s.cursor != 2 || len(s.items) != 2 {
		t.Fatal("missing messages")
	}
	if s.receive([]letter{{ID: 3, To: "wrong@badexample.org"}}) == nil {
		t.Fatal("wrong domain")
	}
}
