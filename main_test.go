package main

import (
	"bytes"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"net/url"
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

const testGrant = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"

func testHeaders(r *http.Request) {
	r.Header.Set("X-Mimaji", "1")
	r.Header.Set("X-Mimaji-Web", testGrant[:32])
	r.Header.Set("X-Mimaji-Mail", testGrant)
}
func testSession(t *testing.T) *http.Cookie {
	t.Helper()
	t.Setenv("DATA_DIR", t.TempDir())
	t.Setenv("MIMAJI_MAIL_GRANT_SHA256", fmt.Sprintf("%x", sha256.Sum256([]byte(testGrant))))
	t.Setenv("MIMAJI_ACCESS", "")
	sessions = map[string]time.Time{}
	failures = nil
	initStore()
	r := httptest.NewRequest("POST", "/api/connect", bytes.NewBufferString(code))
	testHeaders(r)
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
	testHeaders(r)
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
	testHeaders(r)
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
	defer func() { interactiveToken = "" }()
	secret := fmt.Sprintf("%064x", 1)
	c := testSession(t)
	t.Setenv("MIMAJI_MAIL_DOMAIN", "example.org")
	old := mailClient.Transport
	defer func() { mailClient.Transport = old }()
	status := 200
	calls := 0
	mailClient.Transport = fakeTransport(func(r *http.Request) (*http.Response, error) {
		calls++
		if r.Header.Get("Authorization") != "Bearer "+secret || r.URL.Host != "mail.example.org" || r.URL.Scheme != "https" || r.Header.Get("Cookie") != "" || (r.URL.Query().Get("e") != "a+b@sub.example.org" && r.URL.Query().Get("e") != "test@example.org") {
			t.Fatal("bad upstream")
		}
		if r.URL.Path == "/api/mail" && r.URL.Query().Get("id") != "a&b" {
			t.Fatal("id")
		}
		return &http.Response{StatusCode: status, Body: io.NopCloser(bytes.NewBufferString(`{"ok":true,"items":[]}`))}, nil
	})
	check := func(method, path string, auth bool, want int) {
		r := httptest.NewRequest(method, "/api/mailcode"+path, nil)
		testHeaders(r)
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
	check("GET", q, true, 503)
	interactiveToken = secret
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
		testHeaders(r)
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

func TestReplayPaginationAndLog(t *testing.T) {
	cookie := testSession(t)
	defer func() { inbox = inboxState{} }()
	reload := func() {
		t.Helper()
		if err := inbox.load("example.org"); err != nil {
			t.Fatal(err)
		}
	}
	reload()
	makeMsg := func(n int64) letter {
		return letter{ID: n, To: "private@example.org", Code: "987654", Subject: "synthetic subject", Text: "test body"}
	}
	add := func(ids ...int64) {
		var a []letter
		for _, id := range ids {
			a = append(a, makeMsg(id))
		}
		if err := inbox.receive(a); err != nil {
			t.Fatal(err)
		}
	}
	apiCall := func(method, path string) []byte {
		t.Helper()
		r := httptest.NewRequest(method, "/api/inbox"+path, nil)
		testHeaders(r)
		r.AddCookie(cookie)
		w := httptest.NewRecorder()
		api(w, r)
		if w.Code != 200 {
			t.Fatalf("unexpected status %d", w.Code)
		}
		return w.Body.Bytes()
	}
	add(1, 3, 2, 2)
	if len(inbox.items) != 3 || inbox.cursor != 3 {
		t.Fatal("out of order")
	}
	page := inbox.list(url.Values{"limit": {"2"}})
	if page["next"] != "2" || len(page["items"].([]letter)) != 2 {
		t.Fatal("first page")
	}
	add(5, 4)
	if last := inbox.list(url.Values{"limit": {"2"}, "before": {"2"}})["items"].([]letter); len(last) != 1 || last[0].ID != 1 {
		t.Fatal("paging shifted")
	}
	apiCall("POST", "/delete?id=3")
	delta := inbox.list(url.Values{"limit": {"30"}, "since": {page["revision"].(string)}})
	if delta["delta"] != true || len(delta["items"].([]letter)) != 2 || delta["removed"].([]int64)[0] != 3 {
		t.Fatal("delta")
	}
	reload()
	add(3, 2, 1, 4, 5)
	if len(inbox.items) != 4 || inbox.items[3].ID != 0 {
		t.Fatal("replay after restart")
	}
	if inbox.list(url.Values{"limit": {"30"}, "since": {page["revision"].(string)}})["delta"] == true {
		t.Fatal("stale revision")
	}
	logs := apiCall("GET", "/log")
	for _, v := range []string{"private", "987654", "synthetic subject", "test body", "@example"} {
		if bytes.Contains(logs, []byte(v)) {
			t.Fatal("sensitive log")
		}
	}
	if !bytes.Contains(logs, []byte("删除成功")) || !bytes.Contains(logs, []byte("收件成功")) {
		t.Fatal("events not persistent")
	}
}
func TestLargeInboxWindow(t *testing.T) {
	s := inboxState{epoch: "test", items: map[int64]letter{}}
	for n := int64(10000); n > 0; n-- {
		s.items[n] = letter{ID: n, Subject: "synthetic"}
		s.changed(n, false)
	}
	first := s.list(url.Values{"limit": {"30"}})
	if first["total"] != 10000 || first["next"] != "9971" || len(first["items"].([]letter)) != 30 {
		t.Fatal("page limit")
	}
	next := s.list(url.Values{"limit": {"30"}, "since": {first["revision"].(string)}})
	if next["delta"] != true || len(next["items"].([]letter)) != 0 {
		t.Fatal("unchanged page")
	}
	b, _ := json.Marshal(next)
	t.Logf("10000 rows: 30 initial, 0 unchanged, %d bytes", len(b))
}
func TestLegacyGapsStayDeleted(t *testing.T) {
	testSession(t)
	var s inboxState
	if e := s.load("example.org"); e != nil {
		t.Fatal(e)
	}
	if err := atomic("inbox.cursor", []byte("example.org 100")); err != nil {
		t.Fatal(err)
	}
	if err := os.Remove(filepath.Join(dir, "inbox.history")); err != nil {
		t.Fatal(err)
	}
	if e := s.load("example.org"); e != nil {
		t.Fatal(e)
	}
	for _, n := range []int64{99, 102, 101} {
		if err := s.receive([]letter{{ID: n, To: "demo@example.org"}}); err != nil {
			t.Fatal(err)
		}
	}
	if len(s.items) != 2 || s.items[99].ID != 0 {
		t.Fatal("migration floor")
	}
}

func TestNutstore(t *testing.T) {
	cookie := testSession(t)
	data := sampleBox(7)
	if err := atomic("vault.json", data); err != nil {
		t.Fatal(err)
	}
	original := backupHTTP.Transport
	defer func() { backupHTTP.Transport = original }()
	status := 201
	folderStatus := 201
	folders := 0
	calls := 0
	backupHTTP.Transport = fakeTransport(func(r *http.Request) (*http.Response, error) {
		if r.Method == "MKCOL" {
			folders++
			u, p, ok := r.BasicAuth()
			if r.URL.String() != "https://dav.jianguoyun.com/dav/Mimaji/" || !ok || u != "test" || p != "demo" || r.Body != nil {
				t.Fatal("bad collection request")
			}
			return &http.Response{StatusCode: folderStatus, Body: http.NoBody}, nil
		}
		if r.Method == "GET" {
			return &http.Response{StatusCode: 200, Body: io.NopCloser(bytes.NewReader(data))}, nil
		}
		calls++
		b, err := io.ReadAll(r.Body)
		u, p, ok := r.BasicAuth()
		if err != nil || r.Method != "PUT" || r.URL.Scheme != "https" || r.URL.Host != "dav.jianguoyun.com" || !bytes.HasPrefix([]byte(r.URL.Path), []byte("/dav/Mimaji/Mimaji-")) || !bytes.Equal(b, data) || !ok || u != "test" || p != "demo" || r.Header.Get("If-None-Match") != "*" {
			t.Fatal("wrong backup request")
		}
		return &http.Response{StatusCode: status, Body: io.NopCloser(bytes.NewReader(nil)), Header: http.Header{"Location": []string{"https://example.org"}}}, nil
	})
	call := func(auth bool, match string, want int) {
		req := httptest.NewRequest("POST", "/api/nutstore", bytes.NewBufferString("{\"account\":\"test\",\"secret\":\"demo\"}"))
		testHeaders(req)
		req.Header.Set("If-Match", match)
		if auth {
			req.AddCookie(cookie)
		}
		w := httptest.NewRecorder()
		api(w, req)
		if w.Code != want || bytes.Contains(w.Body.Bytes(), []byte("demo")) {
			t.Fatalf("status %d, expected %d", w.Code, want)
		}
	}
	call(false, tag(data), 401)
	call(true, "stale", 412)
	if calls != 0 {
		t.Fatal("unexpected upload")
	}
	call(true, tag(data), 200)
	folderStatus = 403
	call(true, tag(data), 403)
	folderStatus = 405
	status = 401
	call(true, tag(data), 403)
	status = 302
	call(true, tag(data), 502)
	status = 429
	call(true, tag(data), 429)
	if calls != 4 || folders != 5 {
		t.Fatal("unexpected request count")
	}
}

func TestArchiveIsolation(t *testing.T) {
	testSession(t)
	var a, b inboxState
	if err := a.load("example.org"); err != nil {
		t.Fatal(err)
	}
	good := letter{ID: 1, To: "a@example.org", Text: "synthetic"}
	if a.receive([]letter{good, {ID: 2, To: "invalid"}}) == nil || len(a.items) != 0 {
		t.Fatal("partial validation")
	}
	if err := a.receive([]letter{good, {ID: 2, To: "b@example.org"}}); err != nil {
		t.Fatal(err)
	}
	if err := atomic(a.filename(1), []byte("corrupt")); err != nil {
		t.Fatal(err)
	}
	if err := b.load("example.org"); err != nil || len(b.items) != 1 || b.items[2].ID != 2 {
		t.Fatal("healthy entry unavailable", err)
	}
	if data, _ := os.ReadFile(filepath.Join(dir, a.filename(1))); string(data) != "corrupt" {
		t.Fatal("original removed")
	}
}
func TestPendingBodyDoesNotBlockReads(t *testing.T) {
	c := testSession(t)
	r, w := io.Pipe()
	defer w.Close()
	req := httptest.NewRequest("PUT", "/api/vault", r)
	testHeaders(req)
	req.Header.Set("If-None-Match", "*")
	req.AddCookie(c)
	result := make(chan int, 1)
	go func() { rec := httptest.NewRecorder(); api(rec, req); result <- rec.Code }()
	data := sampleBox(2)
	w.Write(data[:1])
	read := make(chan int, 1)
	go func() { read <- requestVault(c, "GET", nil, "").Code }()
	select {
	case status := <-read:
		if status != 204 {
			t.Fatal(status)
		}
	case <-time.After(time.Second):
		t.Fatal("read blocked")
	}
	if requestVault(c, "PUT", sampleBox(3), "*").Code != 204 {
		t.Fatal("write blocked")
	}
	w.Write(data[1:])
	w.Close()
	if <-result != 412 {
		t.Fatal("stale upload accepted")
	}
}

func TestMailGrant(t *testing.T) {
	c := testSession(t)
	grant := string(bytes.Repeat([]byte("a"), 64))
	t.Setenv("MIMAJI_MAIL_GRANT_SHA256", fmt.Sprintf("%x", sha256.Sum256([]byte(grant))))
	for _, path := range []string{"/api/inbox", "/api/inbox/log", "/api/inbox/detail", "/api/inbox/delete", "/api/mailcode", "/api/mailcode/detail"} {
		for _, key := range []string{"", grant + "x", string(bytes.Repeat([]byte("b"), 64)), grant} {
			req := httptest.NewRequest("GET", path, nil)
			req.AddCookie(c)
			testHeaders(req)
			req.Header.Set("X-Mimaji-Mail", key)
			w := httptest.NewRecorder()
			api(w, req)
			if key != grant && w.Code != 403 {
				t.Fatal(path, w.Code)
			}
			if key == grant && path == "/api/inbox" && w.Code != 200 {
				t.Fatal(path, w.Code)
			}
		}
	}
	if requestVault(c, "GET", nil, "").Code != 204 {
		t.Fatal("mail grant must not affect vault")
	}
}

func TestLoginIsolation(t *testing.T) {
	testSession(t)
	check := func(ip, value string, want int) {
		r := httptest.NewRequest("POST", "/api/connect", bytes.NewBufferString(value))
		r.RemoteAddr = ip + ":3456"
		testHeaders(r)
		w := httptest.NewRecorder()
		api(w, r)
		if w.Code != want {
			t.Fatalf("login status %d expected %d", w.Code, want)
		}
	}
	for i := 0; i < 10; i++ {
		check("192.0.2.1", "wrong", 401)
	}
	check("192.0.2.1", code, 429)
	check("192.0.2.2", code, 204)
}

func TestDailySchedule(t *testing.T) {
	cookie := testSession(t)
	defer publishBackup("off", nil, false)
	dest := t.TempDir()
	cred := filepath.Join(t.TempDir(), "private.json")
	os.WriteFile(cred, []byte(`{"account":"fixture","secret":"synthetic-password"}`), 0600)
	original := backupHTTP.Transport
	defer func() { backupHTTP.Transport = original }()
	writes := 0
	status := 201
	backupHTTP.Transport = fakeTransport(func(r *http.Request) (*http.Response, error) {
		if r.URL.Host != "dav.jianguoyun.com" {
			t.Fatal("host")
		}
		if r.Method == "GET" {
			data, _ := os.ReadFile(filepath.Join(dir, "vault.json"))
			return &http.Response{StatusCode: 200, Body: io.NopCloser(bytes.NewReader(data))}, nil
		}
		if r.Method == "PUT" {
			writes++
			if r.Header.Get("If-None-Match") != "*" {
				t.Fatal("overwrite")
			}
		}
		return &http.Response{StatusCode: status, Body: io.NopCloser(bytes.NewReader(nil))}, nil
	})
	now := time.Now()
	dailyCheck(dest, true, cred, now)
	if writes != 0 {
		t.Fatal("empty")
	}
	if atomic("vault.json", sampleBox(1)) != nil {
		t.Fatal()
	}
	dailyCheck(dest, true, cred, now)
	dailyCheck(dest, true, cred, now.Add(25*time.Hour))
	if writes != 1 {
		t.Fatal("unchanged")
	}
	atomic("vault.json", sampleBox(2))
	dailyCheck(dest, true, cred, now.Add(time.Hour))
	if writes != 1 {
		t.Fatal("early")
	}
	status = 507
	dailyCheck(dest, true, cred, now.Add(26*time.Hour))
	if !backupReport.status.Failed {
		t.Fatal("missing failure")
	}
	status = 201
	dailyCheck(dest, true, cred, now.Add(27*time.Hour))
	if backupReport.status.Failed || writes != 2 {
		t.Fatal("retry")
	}
	os.WriteFile(filepath.Join(dest, "manual.json"), []byte("keep"), 0600)
	for i := 3; i <= 34; i++ {
		atomic("vault.json", sampleBox(byte(i)))
		dailyCheck(dest, false, cred, now.Add(time.Duration(i)*24*time.Hour))
	}
	files, _ := filepath.Glob(filepath.Join(dest, "vault-*.json"))
	if len(files) != 30 {
		t.Fatal(len(files))
	}
	if _, err := os.Stat(filepath.Join(dest, "manual.json")); err != nil {
		t.Fatal(err)
	}
	for _, auth := range []bool{false, true} {
		r := httptest.NewRequest("GET", "/api/backups", nil)
		testHeaders(r)
		if auth {
			r.AddCookie(cookie)
		}
		w := httptest.NewRecorder()
		api(w, r)
		if (!auth && w.Code != 401) || (auth && w.Code != 200) || bytes.Contains(w.Body.Bytes(), []byte("synthetic-password")) {
			t.Fatal("report")
		}
	}
}

func TestSevenDayMailAndBatch(t *testing.T) {
	c := testSession(t)
	defer func() { inbox = inboxState{} }()
	s := &inbox
	if err := s.load("example.org"); err != nil {
		t.Fatal(err)
	}
	now := time.Now().UTC().Truncate(time.Second).Add(-time.Hour)
	old := now.Add(-mailLifetime - time.Second)
	for _, date := range []string{old.Format(time.RFC3339), old.In(mailZone).Format(time.DateTime), fmt.Sprint(old.Unix()), fmt.Sprint(old.UnixMilli())} {
		if !expiredMail(letter{Date: date}, now) {
			t.Fatal(date)
		}
	}
	if expiredMail(letter{Date: now.Add(-mailLifetime).Format(time.RFC3339)}, now) {
		t.Fatal("exact boundary")
	}
	if !expiredMail(letter{Date: "unknown", archived: old}, now) {
		t.Fatal("missing date fallback")
	}
	batch := []letter{}
	for i := 1; i <= 42; i++ {
		batch = append(batch, letter{ID: int64(i), To: "first@example.org", Subject: "Login", Code: "123456", Date: now.Format(time.RFC3339)})
	}
	batch[0].Subject = "ALPHA"
	batch[41].Date = old.Format(time.RFC3339)
	if e := s.receive(batch); e != nil || len(s.items) != 41 {
		t.Fatal(e, len(s.items))
	}
	call := func(path, body string, status int) map[string]any {
		r := httptest.NewRequest("POST", "/api/inbox/"+path, bytes.NewBufferString(body))
		r.AddCookie(c)
		testHeaders(r)
		w := httptest.NewRecorder()
		api(w, r)
		if w.Code != status {
			t.Fatalf("%s: %d expected %d", path, w.Code, status)
		}
		var obj map[string]any
		json.Unmarshal(w.Body.Bytes(), &obj)
		return obj
	}
	if call("search?limit=30", "alpha", 200)["total"] != float64(1) {
		t.Fatal("deep search")
	}
	if call("search?limit=30", "123456", 200)["next"] == "" {
		t.Fatal("pagination")
	}
	call("batch-delete", "[1,1]", 400)
	call("batch-delete", "[1,99]", 404)
	if len(s.items) != 41 {
		t.Fatal("partial removal")
	}
	call("batch-delete", "[1,2]", 200)
	s.expire(now.Add(mailLifetime))
	if len(s.items) != 39 {
		t.Fatal("early expiration")
	}
	s.expire(now.Add(mailLifetime + time.Second))
	if len(s.items) != 0 || len(s.ids) != 0 {
		t.Fatal("expiration")
	}
	if e := s.load("example.org"); e != nil {
		t.Fatal(e)
	}
	if e := s.receive(batch); e != nil || len(s.items) != 0 {
		t.Fatal("replay")
	}
	if files, _ := filepath.Glob(filepath.Join(dir, "inbox-*.bin")); len(files) != 0 {
		t.Fatal("leftover files")
	}
}

func TestRepairDailyBackupAfterEdit(t *testing.T) {
	for _, fault := range []string{"missing", "corrupt"} {
		t.Run(fault, func(t *testing.T) {
			testSession(t)
			defer publishBackup("off", nil, false)
			dest := t.TempDir()
			now := time.Now()
			if err := atomic("vault.json", sampleBox(1)); err != nil {
				t.Fatal(err)
			}
			dailyCheck(dest, false, "", now)
			files, err := filepath.Glob(filepath.Join(dest, "vault-*.json"))
			if err != nil || len(files) != 1 {
				t.Fatal(files, err)
			}
			if fault == "missing" {
				err = os.Remove(files[0])
			} else {
				err = os.WriteFile(files[0], []byte("broken"), 0600)
			}
			if err != nil {
				t.Fatal(err)
			}
			next := sampleBox(2)
			if err := atomic("vault.json", next); err != nil {
				t.Fatal(err)
			}
			dailyCheck(dest, false, "", now.Add(time.Hour))
			var state dailyState
			raw, err := os.ReadFile(filepath.Join(dest, "schedule.json"))
			if err != nil || json.Unmarshal(raw, &state) != nil || len(state.Files) == 0 || backupReport.status.Failed {
				t.Fatal("repair failed", err)
			}
			got, err := os.ReadFile(filepath.Join(dest, state.Files[0]))
			if err != nil || !bytes.Equal(got, next) || state.Local != tag(next) {
				t.Fatal("latest copy does not match current vault")
			}
		})
	}
}

func TestResumeDailyCopy(t *testing.T) {
	testSession(t)
	defer publishBackup("off", nil, false)
	folder := t.TempDir()
	now := time.Now()
	b := sampleBox(7)
	name := "vault-20250101-010203-abcdefghijkl.json"
	owner, err := backupIdentity()
	if err != nil {
		t.Fatal(err)
	}
	state := dailyState{Owner: owner, PendingLocal: &pendingCopy{name, tag(b), now.UnixMilli()}}
	raw, _ := json.Marshal(state)
	for file, data := range map[string][]byte{name: b, "schedule.json": raw, "dav.json": []byte(`{"Account":"fixture","Secret":"synthetic"}`)} {
		if err := atomicAt(folder, file, data); err != nil {
			t.Fatal(err)
		}
	}
	if err := atomic("vault.json", b); err != nil {
		t.Fatal(err)
	}
	old := backupHTTP.Transport
	defer func() { backupHTTP.Transport = old }()
	puts, gets := 0, 0
	var path string
	backupHTTP.Transport = fakeTransport(func(r *http.Request) (*http.Response, error) {
		switch r.Method {
		case "PUT":
			puts++
			path = r.URL.Path
			return nil, io.ErrUnexpectedEOF
		case "GET":
			gets++
			if path != r.URL.Path {
				t.Fatal("wrong pending backup")
			}
			return &http.Response{StatusCode: 200, Body: io.NopCloser(bytes.NewReader(b))}, nil
		}
		return &http.Response{StatusCode: 201, Body: http.NoBody}, nil
	})
	cred := filepath.Join(folder, "dav.json")
	dailyCheck(folder, true, cred, now)
	if !backupReport.status.Failed {
		t.Fatal("expected ambiguous PUT")
	}
	dailyCheck(folder, true, cred, now.Add(15*time.Minute))
	files, _ := filepath.Glob(filepath.Join(folder, "vault-*.json"))
	data, err := os.ReadFile(filepath.Join(folder, "schedule.json"))
	var result dailyState
	if err != nil || json.Unmarshal(data, &result) != nil || result.PendingCloud != nil || result.PendingLocal != nil || result.Cloud != tag(b) || len(files) != 1 || len(result.Files) != 1 || result.Files[0] != name || puts != 1 || gets != 1 || backupReport.status.Failed {
		t.Fatalf("resume: %s puts=%d gets=%d", data, puts, gets)
	}
}

// On a stale 404 the retry must target the same object and retain If-None-Match.
// A 412 alone is not sufficient evidence of success.
func TestDailyDelayedRemoteVisibility(t *testing.T) {
	testSession(t)
	defer publishBackup("off", nil, false)
	folder := t.TempDir()
	now := time.Now()
	b := sampleBox(8)
	name := "Mimaji-20250101-010203-abcdefghij.json"
	owner, idErr := backupIdentity()
	if idErr != nil {
		t.Fatal(idErr)
	}
	state := dailyState{Owner: owner, PendingCloud: &pendingCopy{name, tag(b), now.UnixMilli()}}
	raw, _ := json.Marshal(state)
	if err := atomic("vault.json", b); err != nil {
		t.Fatal(err)
	}
	if err := atomicAt(folder, "schedule.json", raw); err != nil {
		t.Fatal(err)
	}
	cred := filepath.Join(t.TempDir(), "dav.json")
	if err := os.WriteFile(cred, []byte(`{"Account":"fixture","Secret":"synthetic"}`), 0600); err != nil {
		t.Fatal(err)
	}
	old := backupHTTP.Transport
	defer func() { backupHTTP.Transport = old }()
	gets, puts := 0, 0
	backupHTTP.Transport = fakeTransport(func(r *http.Request) (*http.Response, error) {
		res := &http.Response{StatusCode: 405, Body: http.NoBody}
		if r.Method == "MKCOL" {
			return res, nil
		}
		if r.URL.String() != davFolder+name {
			t.Fatal("changed pending destination")
		}
		switch r.Method {
		case "GET":
			gets++
			switch gets {
			case 1:
				res.StatusCode = 503
			case 2:
				res.StatusCode = 404
			default:
				res.StatusCode = 200
				res.Body = io.NopCloser(bytes.NewReader(b))
			}
		case "PUT":
			puts++
			if r.Header.Get("If-None-Match") != "*" {
				t.Fatal("unconditional upload")
			}
			res.StatusCode = 412
		}
		return res, nil
	})
	for i := 0; i < 3; i++ {
		dailyCheck(folder, true, cred, now.Add(time.Duration(i)*15*time.Minute))
		if backupReport.status.Failed != (i < 2) {
			t.Fatalf("unexpected state at step %d: %+v", i, backupReport.status)
		}
	}
	if puts != 1 || gets != 3 {
		t.Fatalf("gets=%d puts=%d", gets, puts)
	}
}

func TestSharedBackupIsolation(t *testing.T) {
	testSession(t)
	defer publishBackup("off", nil, false)
	a, b, volume := dir, t.TempDir(), t.TempDir()
	defer func() { dir = a }()
	now := time.Now()
	for i := 0; i < 40; i++ {
		for j, root := range []string{a, b} {
			dir = root
			if e := atomic("vault.json", sampleBox(byte(i+j+1))); e != nil {
				t.Fatal(e)
			}
			dailyCheck(volume, false, "", now.Add(time.Duration(24*i+12*j)*time.Hour))
			if backupReport.status.Failed {
				t.Fatal(backupReport.status)
			}
		}
	}
	id, e := backupIdentity()
	if e != nil {
		t.Fatal(e)
	}
	for j, path := range []string{volume, filepath.Join(volume, id)} {
		files, e := filepath.Glob(filepath.Join(path, "vault-*.json"))
		if e != nil || len(files) != 30 {
			t.Fatalf("library %d: %d copies %v", j, len(files), e)
		}
		var state dailyState
		raw, e := os.ReadFile(filepath.Join(path, "schedule.json"))
		if e != nil || json.Unmarshal(raw, &state) != nil || state.Local != tag(sampleBox(byte(40+j))) || len(state.Digests) != 30 {
			t.Fatal("unexpected rotation", j)
		}
	}
}
func TestBackupHistoryAudit(t *testing.T) {
	testSession(t)
	defer publishBackup("off", nil, false)
	folder := t.TempDir()
	now := time.Now()
	for i := 0; i < 3; i++ {
		if e := atomic("vault.json", sampleBox(byte(i+1))); e != nil {
			t.Fatal(e)
		}
		dailyCheck(folder, false, "", now.Add(time.Duration(i)*24*time.Hour))
	}
	files, _ := filepath.Glob(filepath.Join(folder, "vault-*.json"))
	if len(files) != 3 {
		t.Fatal(files)
	}
	if e := os.Remove(files[0]); e != nil {
		t.Fatal(e)
	}
	if e := os.WriteFile(files[1], []byte("damaged"), 0600); e != nil {
		t.Fatal(e)
	}
	dailyCheck(folder, false, "", now.Add(49*time.Hour))
	var s dailyState
	raw, e := os.ReadFile(filepath.Join(folder, "schedule.json"))
	if e != nil || json.Unmarshal(raw, &s) != nil || s.Warning == "" || len(s.Files) != 1 || s.Files[0] != filepath.Base(files[2]) {
		t.Fatal(string(raw))
	}
	if _, e = os.Stat(files[1]); e != nil {
		t.Fatal("damaged file should be preserved")
	}
}

func TestLegacyBackupMigration(t *testing.T) {
	testSession(t)
	defer publishBackup("off", nil, false)
	dest := t.TempDir()
	legacy := []byte(`{"Files":["vault-20250101-010203-abcdefghijkl.json"]}`)
	if e := atomicAt(dest, "schedule.json", legacy); e != nil {
		t.Fatal(e)
	}
	if e := atomic("vault.json", sampleBox(7)); e != nil {
		t.Fatal(e)
	}
	dailyCheck(dest, false, "", time.Now())
	raw, e := os.ReadFile(filepath.Join(dest, "schedule.json"))
	if e != nil || !bytes.Equal(raw, legacy) || !backupReport.status.Warning {
		t.Fatal("legacy index modified or warning absent")
	}
	id, e := backupIdentity()
	if e != nil {
		t.Fatal(e)
	}
	files, e := filepath.Glob(filepath.Join(dest, id, "vault-*.json"))
	if e != nil || len(files) != 1 {
		t.Fatal(files, e)
	}
}

func TestOfflineRetention(t *testing.T) {
	testSession(t)
	t.Setenv("MIMAJI_INBOX_TOKEN", "")
	var s inboxState
	if !prepareLocalInbox(&s, "example.org", time.Now()) {
		t.Fatal("init")
	}
	batch := []letter{{ID: 7, To: "mail@example.org", Date: time.Now().UTC().Format(time.RFC3339)}}
	if e := s.receive(batch); e != nil {
		t.Fatal(e)
	}
	if !prepareLocalInbox(&s, "example.org", time.Now().Add(8*24*time.Hour)) || len(s.items) != 0 || !s.history.Deleted[7] {
		t.Fatal("retention")
	}
	if e := s.receive(batch); e != nil || len(s.items) != 0 {
		t.Fatal("replayed deleted mail", e)
	}
}
func TestDomainRotation(t *testing.T) {
	testSession(t)
	var s inboxState
	if e := s.load("example.org"); e != nil {
		t.Fatal(e)
	}
	old := mailClient.Transport
	defer func() { mailClient.Transport = old }()
	for i, slot := range []string{"0", "1", "0"} {
		mailClient.Transport = fakeTransport(func(r *http.Request) (*http.Response, error) {
			if r.Header.Get("X-Inbox-Root") != "example.org" || r.Header.Get("X-Inbox-Slot") != slot {
				t.Fatal("wrong domain slot")
			}
			if (i == 2) != (r.Header.Get("X-Inbox-Head") == "first") {
				t.Fatal("cross-domain cursor")
			}
			return &http.Response{StatusCode: 200, Body: io.NopCloser(bytes.NewBufferString(`{"ok":true,"domains":2,"head":"first","items":[]}`))}, nil
		})
		if !s.syncMail("fixture") {
			t.Fatal("sync")
		}
	}
}

func TestCompactDeletionReplay(t *testing.T) {
	testSession(t)
	t.Setenv("MIMAJI_LEGACY_HISTORY", "")
	var s inboxState
	if e := s.load("example.org"); e != nil {
		t.Fatal(e)
	}
	for i := int64(1); i <= 10000; i++ {
		s.history.Deleted[2*i] = true
	}
	s.history.Deleted[9007199254740991] = true
	if e := s.saveHistory(); e != nil {
		t.Fatal(e)
	}
	raw, e := os.ReadFile(filepath.Join(dir, "inbox.history"))
	if e != nil || len(raw) > 15000 {
		t.Fatal(len(raw), e)
	}
	var packed packedHistory
	if json.Unmarshal(raw, &packed) != nil || len(packed.Deltas) == 0 {
		t.Fatal("missing deltas")
	}
	packed.Deltas[0]++
	broken, _ := json.Marshal(packed)
	if _, _, e := decodeHistory(broken, "example.org"); e == nil {
		t.Fatal("corrupt history accepted")
	}
	if e := s.load("example.org"); e != nil {
		t.Fatal(e)
	}
	if e := s.receive([]letter{{ID: 2, To: "a@example.org"}, {ID: 3, To: "a@example.org"}}); e != nil || len(s.items) != 1 || s.items[3].ID != 3 {
		t.Fatal("replay", e)
	}
	t.Setenv("MIMAJI_LEGACY_HISTORY", "1")
	if e := s.load("example.org"); e != nil {
		t.Fatal(e)
	}
	raw, e = os.ReadFile(filepath.Join(dir, "inbox.history"))
	var old archiveHistory
	if e != nil || json.Unmarshal(raw, &old) != nil || len(old.Deleted) != 10001 || !old.Deleted[9007199254740991] {
		t.Fatal("downgrade", e)
	}
	t.Log("legacy bytes", len(raw), "packed deltas", len(packed.Deltas))
}

func TestIncrementalDeletionHistory(t *testing.T) {
	testSession(t)
	t.Setenv("MIMAJI_LEGACY_HISTORY", "")
	var s inboxState
	if e := s.load("example.org"); e != nil {
		t.Fatal(e)
	}
	for id := int64(1); id <= 1024; id++ {
		s.history.Deleted[id] = true
	}
	if e := s.saveHistory(); e != nil {
		t.Fatal(e)
	}
	path := filepath.Join(dir, "inbox.history")
	read := func() []byte {
		b, e := os.ReadFile(path)
		if e != nil {
			t.Fatal(e)
		}
		return b
	}
	checkpoint := read()
	for _, id := range []int64{1200, 1100} {
		if e := s.receive([]letter{{ID: id, To: "a@example.org"}}); e != nil {
			t.Fatal(e)
		}
		if s.removeIDs([]int64{id}, "test") != 200 {
			t.Fatal("remove")
		}
	}
	journal := read()
	if !bytes.HasPrefix(journal, checkpoint) || bytes.Count(journal, []byte{'\n'}) != 2 {
		t.Fatal("checkpoint overwritten")
	}
	if e := s.load("example.org"); e != nil || !s.history.Deleted[1100] || !s.history.Deleted[1200] {
		t.Fatal("lost markers", e)
	}
	if e := atomic("inbox.history", journal[:len(journal)-1]); e != nil {
		t.Fatal(e)
	}
	var damaged inboxState
	if damaged.load("example.org") == nil {
		t.Fatal("accepted torn write")
	}
	if e := atomic("inbox.history", journal); e != nil {
		t.Fatal(e)
	}
	var batch []int64
	for id := int64(2000); id < 3022; id++ {
		batch = append(batch, id)
		s.history.Deleted[id] = true
	}
	if e := s.commitDeletions(batch); e != nil {
		t.Fatal(e)
	}
	if bytes.Contains(read(), []byte{'\n'}) {
		t.Fatal("no compaction")
	}
	if e := s.load("example.org"); e != nil || len(s.history.Deleted) != 2048 {
		t.Fatal("checkpoint", e)
	}
}

func TestNativeDevicePairing(t *testing.T) {
	browser := testSession(t)
	pair := func(secret string, status int) *http.Cookie {
		r := httptest.NewRequest("POST", "/api/connect", bytes.NewBufferString(secret))
		testHeaders(r)
		r.Header.Set("X-Mimaji-Pair", "mobile-v1")
		w := httptest.NewRecorder()
		api(w, r)
		if w.Code != status {
			t.Fatalf("pairing: %d", w.Code)
		}
		if status != 204 {
			return nil
		}
		return w.Result().Cookies()[0]
	}
	pair("wrong", 401)
	phone := pair(code, 204)
	tablet := pair(code, 204)
	if phone.Value == tablet.Value || browser.MaxAge != 604800 || phone.MaxAge != 0 {
		t.Fatal("device isolation")
	}
	buf, e := os.ReadFile(filepath.Join(dir, pairedFile))
	if e != nil || bytes.Contains(buf, []byte(phone.Value)) || bytes.Contains(buf, []byte(code)) {
		t.Fatal("device registry", e)
	}
	sessions = map[string]time.Time{}
	paired = nil
	initStore()
	if requestVault(browser, "GET", nil, "").Code != 401 || requestVault(phone, "PUT", sampleBox(1), "*").Code != 204 || requestVault(tablet, "GET", nil, "").Code != 200 {
		t.Fatal("restart")
	}
	r := httptest.NewRequest("POST", "/api/logout", nil)
	r.AddCookie(phone)
	testHeaders(r)
	w := httptest.NewRecorder()
	api(w, r)
	initStore()
	if w.Code != 204 || requestVault(phone, "GET", nil, "").Code != 401 || requestVault(tablet, "GET", nil, "").Code != 200 {
		t.Fatal("individual revocation")
	}
	t.Setenv("MIMAJI_ACCESS", random())
	initStore()
	if requestVault(tablet, "GET", nil, "").Code != 401 || requestVault(tablet, "PUT", sampleBox(2), tag(sampleBox(1))).Code != 401 {
		t.Fatal("old device survived rotation")
	}
	if e := atomic(pairedFile, []byte("broken")); e != nil {
		t.Fatal(e)
	}
	initStore()
	pair(code, 503)
}

func TestWebBindingAndMailDefaults(t *testing.T) {
	c := testSession(t)
	t.Setenv("MIMAJI_MAIL_GRANT_SHA256", "")
	for _, path := range []string{"/api/vault", "/api/logout", "/api/inbox"} {
		for _, key := range []string{"", "ba" + testGrant[:30], testGrant[:32]} {
			method := "GET"
			if path == "/api/logout" {
				method = "POST"
				if key == testGrant[:32] {
					continue
				}
			}
			r := httptest.NewRequest(method, path, nil)
			r.AddCookie(c)
			testHeaders(r)
			r.Header.Set("X-Mimaji-Web", key)
			w := httptest.NewRecorder()
			api(w, r)
			want := 401
			if key == testGrant[:32] {
				want = 204
				if path == "/api/inbox" {
					want = 403
				}
			}
			if w.Code != want {
				t.Fatal(path, w.Code)
			}
		}
	}
}
func TestArchiveQuotaRestart(t *testing.T) {
	testSession(t)
	t.Setenv("MIMAJI_MAIL_QUOTA_MIB", "1")
	var s inboxState
	if e := s.load("example.org"); e != nil {
		t.Fatal(e)
	}
	m := letter{ID: 1, To: "x@example.org", Text: string(bytes.Repeat([]byte("a"), 144001))}
	if s.receive([]letter{m}) == nil {
		t.Fatal("oversize")
	}
	m.Text = m.Text[:140000]
	for ; m.ID < 8; m.ID++ {
		if e := s.receive([]letter{m}); e != nil {
			t.Fatal(e)
		}
	}
	if s.receive([]letter{m}) == nil || s.cursor != 7 || !s.full {
		t.Fatal("quota")
	}
	var next inboxState
	if next.load("example.org") != nil || next.used != s.used || next.receive([]letter{m}) == nil {
		t.Fatal("restart")
	}
	if next.removeIDs([]int64{1}, "delete") != 200 || next.receive([]letter{m}) != nil || next.cursor != 8 {
		t.Fatal("resume")
	}
}
func TestBackupReadbackMismatch(t *testing.T) {
	old := backupHTTP.Transport
	defer func() { backupHTTP.Transport = old }()
	backupHTTP.Transport = fakeTransport(func(r *http.Request) (*http.Response, error) {
		return &http.Response{StatusCode: 200, Body: http.NoBody}, nil
	})
	if _, stage, status := uploadBackup(httptest.NewRequest("GET", "/", nil).Context(), sampleBox(1), "test", "test"); stage != "GET" || status == 0 {
		t.Fatal(stage, status)
	}
}

func TestAutomaticMailGrant(t *testing.T) {
	c := testSession(t)
	t.Setenv("MIMAJI_MAIL_GRANT_SHA256", "")
	box := sampleBox(9)
	if requestVault(c, "PUT", box, "*").Code != 204 {
		t.Fatal("vault")
	}
	check := func(method, path, grant, base string, want int) {
		r := httptest.NewRequest(method, path, nil)
		testHeaders(r)
		r.AddCookie(c)
		r.Header.Set("X-Mimaji-Mail", grant)
		r.Header.Set("If-Match", base)
		w := httptest.NewRecorder()
		api(w, r)
		if w.Code != want {
			t.Fatal(path, w.Code, want)
		}
	}
	const setup = "/api/mail-grant"
	check("GET", "/api/inbox", testGrant, "", 403)
	check("POST", setup, testGrant, "stale", 412)
	check("POST", setup, "", tag(box), 400)
	key := c.Value + "." + testGrant[:32]
	sessions[key] = time.Now().Add(time.Hour)
	check("POST", setup, testGrant, tag(box), 403)
	sessions[key] = time.Now().Add(7 * 24 * time.Hour)
	check("POST", setup, testGrant, tag(box), 204)
	check("POST", setup, testGrant, tag(box), 204)
	other := "b" + testGrant[1:]
	check("POST", setup, other, tag(box), 409)
	initStore()
	data, e := os.ReadFile(filepath.Join(dir, mailVerifierFile))
	if e != nil || string(data) != fmt.Sprintf("%x", sha256.Sum256([]byte(testGrant))) {
		t.Fatal("persist")
	}
	check("GET", "/api/inbox", testGrant, "", 200)
	check("GET", "/api/inbox", other, "", 403)
	t.Setenv("MIMAJI_MAIL_GRANT_SHA256", fmt.Sprintf("%x", sha256.Sum256([]byte(other))))
	check("GET", "/api/inbox", other, "", 200)
	check("POST", setup, testGrant, tag(box), 409)
	t.Setenv("MIMAJI_MAIL_GRANT_SHA256", "")
	if atomic(mailVerifierFile, []byte("bad")) != nil {
		t.Fatal("fixture")
	}
	check("POST", setup, testGrant, tag(box), 503)
	check("GET", "/api/inbox", testGrant, "", 403)
}

func TestMobileUpdates(t *testing.T) {
	dir := t.TempDir()
	for _, n := range []string{"Mimaji-2.1.9.apk", "Mimaji-2.1.10.apk", "Mimaji-2.1.11-debug.apk", "Mimaji-iOS-2.1.11-unsigned.ipa", "Mimaji-iOS-2.1.12-AutoFill-unsigned.ipa"} {
		if err := os.WriteFile(filepath.Join(dir, n), []byte(n), 0600); err != nil {
			t.Fatal(err)
		}
	}
	for platform, want := range map[string]string{"android": "Mimaji-2.1.10.apk", "ios": "Mimaji-iOS-2.1.11-unsigned.ipa", "autofill": "Mimaji-iOS-2.1.12-AutoFill-unsigned.ipa"} {
		get := func(extra string) *httptest.ResponseRecorder {
			w := httptest.NewRecorder()
			mobileUpdate(w, httptest.NewRequest("GET", "/?platform="+platform+extra, nil), dir)
			return w
		}
		var m struct{ Name, Sha256 string }
		if json.Unmarshal(get("").Body.Bytes(), &m) != nil || m.Name != want || m.Sha256 != fmt.Sprintf("%x", sha256.Sum256([]byte(want))) || get("&download="+want).Body.String() != want || get("&download=../vault").Code != 404 {
			t.Fatal(platform)
		}
	}
}
