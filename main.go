package main

import (
	"bytes"
	"context"
	"crypto/aes"
	"crypto/cipher"
	"crypto/rand"
	"crypto/sha256"
	"crypto/subtle"
	"embed"
	"encoding/base64"
	"encoding/binary"
	"encoding/json"
	"fmt"
	"io"
	"io/fs"
	"log"
	"net/http"
	"net/netip"
	"net/url"
	"os"
	"path/filepath"
	"regexp"
	"runtime"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"
)

//go:embed public/app.css
//go:embed public/app.js
//go:embed public/catalog.js
//go:embed public/core.js
//go:embed public/events.js
//go:embed public/identity.js
//go:embed public/index.html
//go:embed public/lobe-license.txt
//go:embed public/logo.svg
//go:embed public/lucide-license.txt
//go:embed public/navigation.js
//go:embed public/phone.js
//go:embed public/resources.js
//go:embed public/transfer.js
//go:embed public/views.js
//go:embed public/wall.svg
var files embed.FS
var dir, code string
var mu sync.Mutex
var sessions = map[string]time.Time{}

// Only random device credentials are held by the apps. The NAS stores
// verifiers bound to the current access code, never the bearer values.
const pairedFile = "paired-devices.json"

var paired map[string]bool

func loadPairs() {
	paired = map[string]bool{}
	data, err := os.ReadFile(filepath.Join(dir, pairedFile))
	if os.IsNotExist(err) {
		return
	}
	if err != nil || json.Unmarshal(data, &paired) != nil || paired == nil {
		paired = nil
		log.Print("Cannot read paired devices; mobile pairing disabled")
	}
}
func deviceVerifier(sid string) string {
	return fmt.Sprintf("%x", sha256.Sum256([]byte(code+"\x00"+sid)))
}
func trusted(sid string) bool {
	return len(sid) == 35 && strings.HasPrefix(sid, "m1_") && paired[deviceVerifier(sid)]
}

// Called with mu held. A failed disk write must not change active grants.
func updatePairs(old, next string) error {
	if paired == nil {
		return fmt.Errorf("device registry unavailable")
	}
	updated := make(map[string]bool, len(paired)+1)
	for id, ok := range paired {
		if ok {
			updated[id] = true
		}
	}
	if old != "" {
		delete(updated, deviceVerifier(old))
	}
	if next != "" {
		updated[deviceVerifier(next)] = true
	}
	raw, err := json.Marshal(updated)
	if err != nil {
		return err
	}
	if err = atomic(pairedFile, raw); err != nil {
		return err
	}
	paired = updated
	return nil
}

type loginFailure struct {
	peer netip.Addr
	at   time.Time
}

var failures []loginFailure
var interactiveToken string

const limit = 16 << 20
const largeLimit = 40 << 20

func uploadLimit() int64 {
	if os.Getenv("MIMAJI_LARGE_VAULT") == "1" {
		return largeLimit
	}
	return limit
}

func random() string {
	b := make([]byte, 24)
	rand.Read(b)
	return base64.RawURLEncoding.EncodeToString(b)
}
func atomic(name string, b []byte) error { return atomicAt(dir, name, b) }
func atomicAt(dir, name string, b []byte) error {
	f, e := os.CreateTemp(dir, ".write-")
	if e != nil {
		return e
	}
	defer os.Remove(f.Name())
	_, e = f.Write(b)
	if e == nil {
		e = f.Sync()
	}
	ce := f.Close()
	if e != nil {
		return e
	}
	if ce != nil {
		return ce
	}
	if e = os.Rename(f.Name(), filepath.Join(dir, name)); e != nil {
		return e
	}
	if d, err := os.Open(dir); err == nil {
		if err := d.Sync(); err != nil && runtime.GOOS != "windows" {
			log.Print("Data directory sync failed; verify storage")
		}
		d.Close()
	}
	return nil
}
func env(k, d string) string {
	if v := os.Getenv(k); v != "" {
		return v
	}
	return d
}
func initStore() {
	dir = env("DATA_DIR", "/data")
	if err := os.MkdirAll(dir, 0700); err != nil {
		log.Fatal(err)
	}
	code = strings.TrimSpace(os.Getenv("MIMAJI_ACCESS"))
	if code == "" {
		b, err := os.ReadFile(filepath.Join(dir, "access.txt"))
		if os.IsNotExist(err) {
			code = random()
			if err := atomic("access.txt", []byte(code+"\n")); err != nil {
				log.Fatal(err)
			}
		} else if err != nil {
			log.Fatal(err)
		} else {
			code = strings.TrimSpace(string(b))
		}
		log.Println("Access code is in the mounted data directory: access.txt")
	}
	loadPairs()
	if len(code) < 20 {
		log.Fatal("Access code requires at least 20 bytes")
	}
}

type Box struct {
	Format string `json:"format"`
	Salt   string `json:"salt"`
	IV     string `json:"iv"`
	CT     string `json:"ct"`
}

func valid(body []byte) bool {
	var box Box
	d := json.NewDecoder(bytes.NewReader(body))
	d.DisallowUnknownFields()
	if d.Decode(&box) != nil || d.Decode(&struct{}{}) != io.EOF || box.Format != "mimaji-1" {
		return false
	}
	size := func(s string) int {
		b, e := base64.StdEncoding.DecodeString(s)
		if e != nil {
			return -1
		}
		return len(b)
	}
	return size(box.Salt) == 16 && size(box.IV) == 12 && size(box.CT) > 16
}
func tag(b []byte) string { return fmt.Sprintf("\"%x\"", sha256.Sum256(b)) }

const mailVerifierFile = "mail-grant.sha256"

var grantFormat = regexp.MustCompile("^[a-f0-9]{64}$")

// Missing, invalid and configured are distinct: never replace a damaged verifier.
func mailVerifier() (string, error) {
	value := strings.TrimSpace(os.Getenv("MIMAJI_MAIL_GRANT_SHA256"))
	if value == "" {
		data, err := os.ReadFile(filepath.Join(dir, mailVerifierFile))
		if os.IsNotExist(err) {
			return "", nil
		}
		if err != nil {
			return "", err
		}
		value = strings.TrimSpace(string(data))
	}
	if !grantFormat.MatchString(value) {
		return "", fmt.Errorf("invalid mail verifier")
	}
	return value, nil
}

func grantMatches(r *http.Request, expected string) bool {
	supplied := r.Header.Get("X-Mimaji-Mail")
	digest := fmt.Sprintf("%x", sha256.Sum256([]byte(supplied)))
	return grantFormat.MatchString(supplied) && subtle.ConstantTimeCompare([]byte(expected), []byte(digest)) == 1
}

// Caller holds mu. The vault must be saved first so a failed write cannot
// enable an unrecoverable credential. Retry with the same grant is safe.
func setupMail(w http.ResponseWriter, r *http.Request, expires time.Time) {
	w.Header().Set("Cache-Control", "no-store")
	if expires.IsZero() {
		w.WriteHeader(403)
		return
	}
	expected, err := mailVerifier()
	if err != nil {
		w.WriteHeader(503)
		return
	}
	fresh := time.Until(expires) > 7*24*time.Hour-10*time.Minute
	if r.Method == "GET" {
		w.Header().Set("Content-Type", "application/json")
		json.NewEncoder(w).Encode(map[string]bool{"configured": expected != "", "matched": grantMatches(r, expected), "fresh": fresh})
		return
	}
	if r.Method != "POST" {
		w.WriteHeader(405)
		return
	}
	if expected != "" {
		if !grantMatches(r, expected) {
			w.WriteHeader(409)
			return
		}
		w.WriteHeader(204)
		return
	}
	if !fresh {
		w.WriteHeader(403)
		return
	}
	grant := r.Header.Get("X-Mimaji-Mail")
	if !grantFormat.MatchString(grant) {
		w.WriteHeader(400)
		return
	}
	current, err := os.ReadFile(filepath.Join(dir, "vault.json"))
	if err != nil || !valid(current) || r.Header.Get("If-Match") != tag(current) {
		w.WriteHeader(412)
		return
	}
	if err := atomic(mailVerifierFile, []byte(fmt.Sprintf("%x", sha256.Sum256([]byte(grant))))); err != nil {
		w.WriteHeader(503)
		return
	}
	w.WriteHeader(204)
}

// Cookies follow the hostname across ports. A web session additionally needs
// a random value stored only in the application's origin. Never log either.
var webBinding = regexp.MustCompile("^[0-9a-f]{32}$")

func webKey(sid string, r *http.Request) string {
	b := r.Header.Get("X-Mimaji-Web")
	if len(sid) != 32 || !webBinding.MatchString(b) {
		return ""
	}
	return sid + "." + b
}
func api(w http.ResponseWriter, r *http.Request) {
	fail := func(status int) { http.Error(w, http.StatusText(status), status) }
	site := r.Header.Get("Sec-Fetch-Site")
	if r.Header.Get("X-Mimaji") != "1" || (site != "" && site != "same-origin") ||
		(site != "" && r.Header.Get("X-Mimaji-Pair") == "mobile-v1") {
		fail(403)
		return
	}
	// Read network bodies outside the store lock. Validate the session and ETag again below.
	var login, upload []byte
	var loginErr error
	if r.URL.Path == "/api/connect" && r.Method == "POST" {
		login, loginErr = io.ReadAll(http.MaxBytesReader(w, r.Body, 512))
	}
	if r.URL.Path == "/api/vault" && r.Method == "PUT" {
		c, err := r.Cookie("mmj")
		if err != nil {
			fail(401)
			return
		}
		mu.Lock()
		authorized := time.Now().Before(sessions[webKey(c.Value, r)]) || trusted(c.Value)
		mu.Unlock()
		if !authorized {
			fail(401)
			return
		}
		upload, err = io.ReadAll(http.MaxBytesReader(w, r.Body, uploadLimit()))
		if err != nil {
			fail(413)
			return
		}
		if !valid(upload) {
			fail(400)
			return
		}
	}
	mu.Lock()
	locked := true
	defer func() {
		if locked {
			mu.Unlock()
		}
	}()
	now := time.Now()
	for s, t := range sessions {
		if !now.Before(t) {
			delete(sessions, s)
		}
	}
	cookie := func(value string, age int) {
		http.SetCookie(w, &http.Cookie{Name: "mmj", Value: value, Path: "/", HttpOnly: true, Secure: true, SameSite: http.SameSiteStrictMode, MaxAge: age})
	}
	sid := ""
	if c, e := r.Cookie("mmj"); e == nil {
		sid = c.Value
	}
	if r.URL.Path == "/api/connect" && r.Method == "POST" {
		for len(failures) > 0 && now.Sub(failures[0].at) > time.Minute {
			failures = failures[1:]
		}
		// Never trust caller-supplied forwarding headers.
		addr, _ := netip.ParseAddrPort(r.RemoteAddr)
		peer := addr.Addr().Unmap()
		count := 0
		for _, entry := range failures {
			if entry.peer == peer {
				count++
			}
		}
		if count >= 10 || len(failures) >= 100 {
			fail(429)
			return
		}
		data, err := login, loginErr
		if err != nil || subtle.ConstantTimeCompare(data, []byte(code)) != 1 {
			failures = append(failures, loginFailure{peer, now})
			fail(401)
			return
		}
		if r.Header.Get("X-Mimaji-Pair") == "mobile-v1" {
			id := "m1_" + random()
			if updatePairs(sid, id) != nil {
				fail(503)
				return
			}
			cookie(id, 0)
		} else {
			id := random()
			binding := webKey(id, r)
			if binding == "" {
				fail(403)
				return
			}
			sessions[binding] = now.Add(7 * 24 * time.Hour)
			cookie(id, 604800)
		}
		delete(sessions, webKey(sid, r))
		w.WriteHeader(204)
		return
	}
	if _, ok := sessions[webKey(sid, r)]; !ok && !trusted(sid) {
		fail(401)
		return
	}
	if r.URL.Path == "/api/mail-grant" {
		setupMail(w, r, sessions[webKey(sid, r)])
		return
	}
	if r.URL.Path == "/api/mobile-updates" {
		locked = false
		mu.Unlock()
		mobileUpdate(w, r, "/updates")
		return
	}
	if r.URL.Path == "/api/backups" {
		if r.Method != "GET" {
			fail(405)
			return
		}
		locked = false
		mu.Unlock()
		w.Header().Set("Content-Type", "application/json")
		w.Header().Set("Cache-Control", "private, no-store")
		backupReport.RLock()
		status := backupReport.status
		backupReport.RUnlock()
		json.NewEncoder(w).Encode(status)
		return
	}
	// Mail always requires a second credential. It is stored inside the encrypted vault, never in the session.
	if strings.HasPrefix(r.URL.Path, "/api/inbox") || strings.HasPrefix(r.URL.Path, "/api/mailcode") {
		expected, err := mailVerifier()
		if err != nil || !grantMatches(r, expected) {
			fail(403)
			return
		}
	}
	if r.URL.Path == "/api/inbox" || r.URL.Path == "/api/inbox/log" || r.URL.Path == "/api/inbox/detail" || r.URL.Path == "/api/inbox/delete" || r.URL.Path == "/api/inbox/search" || r.URL.Path == "/api/inbox/batch-delete" {
		locked = false
		mu.Unlock()
		serveInbox(w, r)
		return
	}
	if r.URL.Path == "/api/mailcode" || r.URL.Path == "/api/mailcode/detail" {
		locked = false
		mu.Unlock()
		serveMailCode(w, r)
		return
	}
	if r.URL.Path == "/api/logout" && r.Method == "POST" {
		if trusted(sid) && updatePairs(sid, "") != nil {
			fail(503)
			return
		}
		delete(sessions, webKey(sid, r))
		cookie("", -1)
		w.WriteHeader(204)
		return
	}
	if r.URL.Path != "/api/vault" && r.URL.Path != "/api/nutstore" {
		fail(404)
		return
	}
	current, err := os.ReadFile(filepath.Join(dir, "vault.json"))
	missing := os.IsNotExist(err)
	if !missing && (err != nil || !valid(current)) {
		fail(500)
		return
	}
	if r.URL.Path == "/api/nutstore" {
		locked = false
		mu.Unlock()
		if r.Method != "POST" {
			fail(405)
			return
		}
		if missing || r.Header.Get("If-Match") != tag(current) {
			fail(412)
			return
		}
		sendBackup(w, r, current)
		return
	}
	switch r.Method {
	case "GET":
		if missing {
			w.WriteHeader(204)
			return
		}
		et := tag(current)
		w.Header().Set("ETag", et)
		if r.Header.Get("If-None-Match") == et {
			w.WriteHeader(304)
			return
		}
		w.Header().Set("Content-Type", "application/json")
		w.Write(current)
	case "PUT":
		if missing && r.Header.Get("If-None-Match") != "*" || !missing && r.Header.Get("If-Match") != tag(current) {
			fail(412)
			return
		}
		b := upload
		if !missing {
			n := fmt.Sprintf("previous-%019d.json", now.UnixNano())
			if atomic(n, current) != nil {
				fail(500)
				return
			}
		}
		if atomic("vault.json", b) != nil {
			fail(500)
			return
		}
		old, _ := filepath.Glob(filepath.Join(dir, "previous-*.json"))
		for len(old) > 10 {
			if err := os.Remove(old[0]); err != nil {
				log.Print("Snapshot cleanup failed; verify storage")
				break
			}
			old = old[1:]
		}
		w.Header().Set("ETag", tag(b))
		w.WriteHeader(204)
	default:
		fail(405)
	}
}
func main() {
	initStore()
	startInbox()
	if os.Getenv("MIMAJI_DAILY") == "1" {
		publishBackup("NAS 定时备份已启用，正在首次检查", nil, false)
	}
	go scheduleBackups()
	root, _ := fs.Sub(files, "public")
	static := http.FileServer(http.FS(root))
	handler := http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		h := w.Header()
		h.Set("Cache-Control", "no-store")
		h.Set("X-Content-Type-Options", "nosniff")
		h.Set("Permissions-Policy", "camera=(), microphone=(), geolocation=()")
		h.Set("Referrer-Policy", "no-referrer")
		h.Set("X-Frame-Options", "DENY")
		h.Set("Content-Security-Policy", "default-src 'none'; script-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' data:; connect-src 'self'; frame-ancestors 'none'; base-uri 'none'; form-action 'none'; object-src 'none'")
		if r.URL.Path == "/healthz" {
			io.WriteString(w, "ok")
			return
		}
		if strings.HasPrefix(r.URL.Path, "/api/") {
			api(w, r)
			return
		}
		static.ServeHTTP(w, r)
	})
	s := http.Server{Addr: env("LISTEN", ":8080"), Handler: handler, ReadHeaderTimeout: 5 * time.Second, ReadTimeout: 25 * time.Second, WriteTimeout: 40 * time.Second, IdleTimeout: 60 * time.Second, MaxHeaderBytes: 16384}
	log.Println("Mimaji 1.3.0", s.Addr)
	if cert := os.Getenv("TLS_CERT"); cert != "" {
		log.Fatal(s.ListenAndServeTLS(cert, os.Getenv("TLS_KEY")))
	}
	log.Fatal(s.ListenAndServe())
}

var mailClient = &http.Client{Timeout: 10 * time.Second, CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}
var domainPattern = regexp.MustCompile("^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?([.][a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?)+$")
var localPattern = regexp.MustCompile("^[a-z0-9_+.'%-]{1,64}$")

func serveMailCode(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Cache-Control", "no-store")
	w.Header().Set("Content-Type", "application/json")
	fail := func(status int) { w.WriteHeader(status); io.WriteString(w, `{"ok":false}`) }
	if r.Method != "GET" {
		w.Header().Set("Allow", "GET")
		fail(405)
		return
	}
	root := strings.ToLower(strings.TrimSpace(os.Getenv("MIMAJI_MAIL_DOMAIN")))
	if !domainPattern.MatchString(root) || len(root) > 248 {
		fail(503)
		return
	}
	e := strings.ToLower(strings.TrimSpace(r.URL.Query().Get("e")))
	if !strings.Contains(e, "@") && e != "" {
		e += "@" + root
	}
	local, domain, _ := strings.Cut(e, "@")
	if len(e) > 254 || !localPattern.MatchString(local) || !domainPattern.MatchString(domain) || (domain != root && !strings.HasSuffix(domain, "."+root)) {
		fail(400)
		return
	}
	q := url.Values{"e": {e}}
	path := "/api/code"
	if r.URL.Path == "/api/mailcode/detail" {
		path = "/api/mail"
		id := r.URL.Query().Get("id")
		if strings.TrimSpace(id) == "" || len(id) > 512 {
			fail(400)
			return
		}
		q.Set("id", id)
	}
	req, err := http.NewRequestWithContext(r.Context(), "GET", "https://mail."+root+path+"?"+q.Encode(), nil)
	if err != nil {
		fail(400)
		return
	}
	if len(interactiveToken) != 64 {
		fail(503)
		return
	}
	req.Header.Set("Authorization", "Bearer "+interactiveToken)
	resp, err := mailClient.Do(req)
	if err != nil {
		fail(502)
		return
	}
	defer resp.Body.Close()
	if resp.StatusCode != 200 {
		if resp.StatusCode >= 400 && resp.StatusCode <= 599 {
			fail(resp.StatusCode)
		} else {
			fail(502)
		}
		return
	}
	const limit = 512 << 10
	data, err := io.ReadAll(io.LimitReader(resp.Body, limit+1))
	if err != nil || len(data) > limit || !json.Valid(data) {
		fail(502)
		return
	}
	w.Write(data)
}

// This device-authorized inbox is separate from the end-to-end encrypted vault.
type letter struct {
	archived  time.Time
	searchKey string
	ID        int64  `json:"id"`
	To        string `json:"to"`
	From      string `json:"from"`
	Subject   string `json:"subject"`
	Date      string `json:"date"`
	Code      string `json:"code"`
	Text      string `json:"text,omitempty"`
}
type archiveHistory struct {
	Root string
	// Legacy versions did not record deletion IDs. Never auto-restore old gaps.
	Floor   int64
	Deleted map[int64]bool
}
type change struct {
	rev int64
	id  int64
}
type mailProgress struct {
	scan  int
	known map[int]string
}

// Quota covers actual encrypted message files, including pending unlinks.
// Existing archives remain readable even after an administrator lowers a limit.
const mailCountLimit = 20000

func mailLimit() int64 {
	if raw := os.Getenv("MIMAJI_MAIL_QUOTA_MIB"); raw != "" {
		n, e := strconv.ParseInt(raw, 10, 32)
		if e != nil || n < 1 {
			return 0
		}
		return n << 20
	}
	return 512 << 20
}

type inboxState struct {
	sizes               map[int64]int64
	used                int64
	full                bool
	historySize         int64
	pendingIDs          int
	journalBroken       bool
	slot                int
	progress            map[int]mailProgress
	history             archiveHistory
	ids                 []int64
	epoch               string
	revision            int64
	changes             []change
	events              []string
	lastSuccess         int64
	consecutiveFailures int
	scan                int
	known               map[int]string

	sync.Mutex
	key         cipher.AEAD
	root        string
	cursor      int64
	offline     bool
	retryUnlink map[int64]bool
	items       map[int64]letter
}

var inbox inboxState

func (s *inboxState) filename(id int64) string { return fmt.Sprintf("inbox-%d.bin", id) }
func (s *inboxState) read(id int64) (letter, error) {
	var m letter
	b, err := os.ReadFile(filepath.Join(dir, s.filename(id)))
	if err != nil || len(b) < s.key.NonceSize() {
		return m, fmt.Errorf("invalid mail file")
	}
	n := s.key.NonceSize()
	data, err := s.key.Open(nil, b[:n], b[n:], []byte(s.root+s.filename(id)))
	if err != nil {
		return m, err
	}
	return m, json.Unmarshal(data, &m)
}
func (s *inboxState) load(root string) error {
	s.root = root
	s.sizes = map[int64]int64{}
	s.used = 0
	s.full = false
	s.retryUnlink = map[int64]bool{}
	s.epoch = random()
	s.revision = 0
	s.ids = nil
	s.changes = nil
	s.slot = 0
	s.progress = map[int]mailProgress{}
	s.scan = 2
	s.known = map[int]string{}
	s.lastSuccess = 0
	s.events = []string{}
	if raw, e := os.ReadFile(filepath.Join(dir, "inbox.events")); e == nil {
		if err := json.Unmarshal(raw, &s.events); err != nil {
			s.events = []string{}
		}
	}
	s.items = map[int64]letter{}
	s.cursor = 0
	s.offline = true
	b, err := os.ReadFile(filepath.Join(dir, "inbox.key"))
	if os.IsNotExist(err) {
		existing, scanErr := filepath.Glob(filepath.Join(dir, "inbox-*.bin"))
		if scanErr != nil || len(existing) > 0 {
			return fmt.Errorf("missing inbox key")
		}
		if _, e := os.Stat(filepath.Join(dir, "inbox.cursor")); !os.IsNotExist(e) {
			return fmt.Errorf("missing inbox key")
		}
		b = make([]byte, 32)
		rand.Read(b)
		err = atomic("inbox.key", b)
	}
	if err != nil {
		return err
	}
	block, err := aes.NewCipher(b)
	if err != nil {
		return err
	}
	s.key, err = cipher.NewGCM(block)
	if err != nil {
		return err
	}
	cursor, err := os.ReadFile(filepath.Join(dir, "inbox.cursor"))
	if err == nil {
		if _, err = fmt.Sscanf(string(cursor), root+" %d", &s.cursor); err != nil {
			return err
		}
	} else if !os.IsNotExist(err) {
		return err
	}
	s.pendingIDs = 0
	s.journalBroken = false
	history, err := os.ReadFile(filepath.Join(dir, "inbox.history"))
	s.historySize = int64(len(history))
	if os.IsNotExist(err) {
		s.history = archiveHistory{root, s.cursor, map[int64]bool{}}
		if err = s.saveHistory(); err != nil {
			return err
		}
	} else {
		if err != nil {
			return err
		}
		base, tail, hasBatch := bytes.Cut(history, []byte{'\n'})
		if hasBatch && json.Valid(history) {
			base, tail, hasBatch = history, nil, false
		}
		h, packed, e := decodeHistory(base, root)
		if e != nil {
			return e
		}
		// A checkpoint and its following batches live in the same recovery file.
		for hasBatch {
			var row []byte
			row, tail, hasBatch = bytes.Cut(tail, []byte{'\n'})
			batch, err := readDeletionBatch(row)
			if err != nil || !packed {
				return fmt.Errorf("invalid deletion journal")
			}
			for _, id := range batch {
				if h.Deleted[id] {
					return fmt.Errorf("duplicate deletion marker")
				}
				h.Deleted[id] = true
			}
			s.pendingIDs += len(batch)
		}
		s.history = h
		if (packed && os.Getenv("MIMAJI_LEGACY_HISTORY") == "1") || (!packed && len(h.Deleted) >= 1024 && os.Getenv("MIMAJI_LEGACY_HISTORY") != "1") {
			if e := s.saveHistory(); e != nil {
				return e
			}
		}
	}
	bad := 0
	files, err := os.ReadDir(dir)
	if err != nil {
		return err
	}
	for _, f := range files {
		var id int64
		if _, err := fmt.Sscanf(f.Name(), "inbox-%d.bin", &id); err != nil || s.filename(id) != f.Name() {
			continue
		}
		info, e := f.Info()
		if e != nil {
			return e
		}
		s.sizes[id] = info.Size()
		s.used += info.Size()
		if s.history.Deleted[id] {
			s.retryUnlink[id] = true
			continue
		}
		m, err := s.read(id)
		if err != nil || m.ID != id {
			bad++
			continue
		}
		m.Text = ""
		m.searchKey = mailKey(m)
		m.archived = info.ModTime()
		s.items[id] = m
		s.ids = append(s.ids, id)
	}
	if bad > 0 {
		s.record("损坏邮件已跳过，原文件保留", bad)
	}
	sort.Slice(s.ids, func(i, j int) bool { return s.ids[i] > s.ids[j] })
	return nil
}

// Large deletion sets use sorted positive deltas. Never age out an ID:
// upstream pages may still replay it. Old readers reject a missing Deleted map.
type packedHistory struct {
	Root   string
	Floor  int64
	Deltas []byte
	Digest string
}

func encodeHistory(h archiveHistory) ([]byte, error) {
	if len(h.Deleted) < 1024 || os.Getenv("MIMAJI_LEGACY_HISTORY") == "1" {
		return json.Marshal(h)
	}
	ids := make([]int64, 0, len(h.Deleted))
	for id, deleted := range h.Deleted {
		if !deleted || id <= 0 || id > 9007199254740991 {
			return nil, fmt.Errorf("invalid deletion marker")
		}
		ids = append(ids, id)
	}
	sort.Slice(ids, func(i, j int) bool { return ids[i] < ids[j] })
	var prev int64
	deltas := make([]byte, 0, len(ids))
	for _, id := range ids {
		deltas = binary.AppendUvarint(deltas, uint64(id-prev))
		prev = id
	}
	return json.Marshal(packedHistory{h.Root, h.Floor, deltas, tag(deltas)})
}
func decodeHistory(raw []byte, root string) (archiveHistory, bool, error) {
	var h archiveHistory
	invalid := fmt.Errorf("invalid inbox history")
	if json.Unmarshal(raw, &h) != nil || h.Root != root || h.Floor < 0 {
		return h, false, invalid
	}
	var packed packedHistory
	if json.Unmarshal(raw, &packed) != nil {
		return h, false, invalid
	}
	if h.Deleted != nil {
		if packed.Deltas != nil || packed.Digest != "" {
			return h, false, invalid
		}
		return h, false, nil
	}
	if len(packed.Deltas) == 0 || tag(packed.Deltas) != packed.Digest {
		return h, false, invalid
	}
	h.Deleted = map[int64]bool{}
	var id uint64
	for data := packed.Deltas; len(data) > 0; {
		delta, n := binary.Uvarint(data)
		if n <= 0 || delta == 0 || delta > 9007199254740991-id {
			return h, false, invalid
		}
		id += delta
		h.Deleted[int64(id)] = true
		data = data[n:]
	}
	return h, true, nil
}
func (s *inboxState) saveHistory() error {
	b, e := encodeHistory(s.history)
	if e != nil {
		return e
	}
	if e := atomic("inbox.history", b); e != nil {
		return e
	}
	s.historySize = int64(len(b))
	s.pendingIDs = 0
	return nil
}

func readDeletionBatch(row []byte) ([]int64, error) {
	checksum, payload, ok := bytes.Cut(row, []byte{' '})
	var ids []int64
	if !ok || string(checksum) != tag(payload) || json.Unmarshal(payload, &ids) != nil || len(ids) == 0 {
		return nil, fmt.Errorf("invalid deletion batch")
	}
	for _, id := range ids {
		if id <= 0 || id > 9007199254740991 {
			return nil, fmt.Errorf("invalid deletion id")
		}
	}
	return ids, nil
}

// Caller holds the inbox lock. Commit markers before unlinking any mail.
// Only append after the first packed checkpoint, so legacy readers fail closed.
func (s *inboxState) commitDeletions(ids []int64) error {
	if s.journalBroken {
		return fmt.Errorf("deletion journal needs recovery")
	}
	if len(s.history.Deleted)-len(ids) < 1024 || s.pendingIDs+len(ids) >= 1024 || os.Getenv("MIMAJI_LEGACY_HISTORY") == "1" {
		return s.saveHistory()
	}
	payload, e := json.Marshal(ids)
	if e != nil {
		return e
	}
	row := append([]byte("\n"+tag(payload)+" "), payload...)
	f, e := os.OpenFile(filepath.Join(dir, "inbox.history"), os.O_WRONLY|os.O_APPEND, 0)
	if e != nil {
		return e
	}
	defer f.Close()
	info, e := f.Stat()
	if e != nil || info.Size() != s.historySize {
		return fmt.Errorf("history changed")
	}
	if _, e = f.Write(row); e == nil {
		e = f.Sync()
	}
	if e != nil {
		if f.Truncate(s.historySize) != nil || f.Sync() != nil {
			s.journalBroken = true
		}
		return e
	}
	s.historySize += int64(len(row))
	s.pendingIDs += len(ids)
	return nil
}

// The journal stores only fixed labels, timestamps and aggregate counts.
func (s *inboxState) record(label string, n int) {
	line := time.Now().In(time.FixedZone("CST", 8*3600)).Format("2006-01-02 15:04:05") + "  " + label + " · " + strconv.Itoa(n)
	s.events = append([]string{line}, s.events...)
	if len(s.events) > 150 {
		s.events = s.events[:150]
	}
	b, _ := json.Marshal(s.events)
	if atomic("inbox.events", b) != nil {
		log.Print("Inbox journal unavailable")
	}
}
func (s *inboxState) changed(id int64, deleted bool) {
	i := sort.Search(len(s.ids), func(i int) bool { return s.ids[i] <= id })
	found := i < len(s.ids) && s.ids[i] == id
	if deleted && found {
		s.ids = append(s.ids[:i], s.ids[i+1:]...)
	}
	if !deleted && !found {
		s.ids = append(s.ids, 0)
		copy(s.ids[i+1:], s.ids[i:])
		s.ids[i] = id
	}
	s.revision++
	s.changes = append(s.changes, change{s.revision, id})
	if len(s.changes) > 128 {
		s.changes = s.changes[1:]
	}
}
func mailKey(m letter) string {
	return strings.ToLower(m.To + "\n" + m.From + "\n" + m.Subject + "\n" + m.Code)
}
func (s *inboxState) list(q url.Values) map[string]any {
	ids := s.ids
	term := q.Get("filter")
	matches := func(m letter) bool {
		return term == "" || strings.Contains(m.searchKey, term)
	}
	if term != "" {
		ids = make([]int64, 0)
		for _, id := range s.ids {
			if matches(s.items[id]) {
				ids = append(ids, id)
			}
		}
	}
	// Older native builds expect the full list when no limit is supplied.
	limit := len(ids)
	if q.Has("limit") {
		limit, _ = strconv.Atoi(q.Get("limit"))
		if limit < 1 || limit > 30 {
			limit = 30
		}
	}
	items := []letter{}
	removed := []int64{}
	next := ""
	prefix := s.epoch + "-"
	old, err := strconv.ParseInt(strings.TrimPrefix(q.Get("since"), prefix), 10, 64)
	before, _ := strconv.ParseInt(q.Get("before"), 10, 64)
	delta := before == 0 && err == nil && strings.HasPrefix(q.Get("since"), prefix) && old >= 0 && old <= s.revision && s.revision-old <= int64(len(s.changes)) && s.revision-old <= int64(limit)
	if delta {
		seen := map[int64]bool{}
		for _, c := range s.changes {
			if c.rev <= old || seen[c.id] {
				continue
			}
			seen[c.id] = true
			if item, ok := s.items[c.id]; ok && matches(item) {
				items = append(items, item)
			} else {
				removed = append(removed, c.id)
			}
		}
	} else {
		start := 0
		if before > 0 {
			start = sort.Search(len(ids), func(i int) bool { return ids[i] < before })
		}
		end := min(start+limit, len(ids))
		for _, id := range ids[start:end] {
			items = append(items, s.items[id])
		}
		if end < len(ids) && end > start {
			next = strconv.FormatInt(ids[end-1], 10)
		}
	}
	return map[string]any{"ok": true, "items": items, "configured": s.key != nil, "lookupReady": len(interactiveToken) == 64 && domainPattern.MatchString(strings.ToLower(strings.TrimSpace(os.Getenv("MIMAJI_MAIL_DOMAIN")))), "offline": s.offline, "revision": prefix + strconv.FormatInt(s.revision, 10), "removed": removed, "delta": delta, "next": next, "total": len(ids), "lastSuccess": s.lastSuccess, "archiveBytes": s.used, "quotaBytes": mailLimit(), "quotaCount": mailCountLimit, "archiveCount": len(s.sizes), "quotaFull": s.full || s.used >= mailLimit() || len(s.sizes) >= mailCountLimit}
}
func validLetter(m letter, root string) bool {
	// The Worker clips UTF-16 strings. Allow up to three UTF-8 bytes per unit.
	if len(m.To) > 320 || len(m.From) > 512*3 || len(m.Subject) > 1024*3 ||
		len(m.Date) > 64*3 || len(m.Code) > 64*3 || len(m.Text) > 48000*3 {
		return false
	}
	local, domain, ok := strings.Cut(strings.ToLower(m.To), "@")
	return m.ID > 0 && m.ID <= 9007199254740991 && ok && local != "" && domainPattern.MatchString(domain) && (domain == root || strings.HasSuffix(domain, "."+root))
}
func (s *inboxState) receive(batch []letter) error {
	s.Lock()
	defer s.Unlock()
	for _, m := range batch {
		if !validLetter(m, s.root) {
			return fmt.Errorf("invalid message")
		}
	}
	start := s.revision
	defer func() {
		if n := s.revision - start; n > 0 {
			s.record("收件成功", int(n))
		}
	}()
	for _, m := range batch {
		if m.ID <= 0 || m.ID > 9007199254740991 {
			return fmt.Errorf("invalid message id")
		}
		if _, exists := s.items[m.ID]; exists || m.ID <= s.history.Floor || s.history.Deleted[m.ID] {
			continue
		}
		_, domain, ok := strings.Cut(strings.ToLower(m.To), "@")
		if !ok || (domain != s.root && !strings.HasSuffix(domain, "."+s.root)) {
			return fmt.Errorf("wrong domain")
		}
		m.archived = time.Now()
		if expiredMail(m, m.archived) {
			if m.ID > s.cursor {
				if e := atomic("inbox.cursor", []byte(fmt.Sprintf("%s %d", s.root, m.ID))); e != nil {
					return e
				}
				s.cursor = m.ID
			}
			continue
		}
		data, err := json.Marshal(m)
		if err != nil {
			return err
		}
		nonce := make([]byte, s.key.NonceSize())
		rand.Read(nonce)
		name := s.filename(m.ID)
		size := int64(len(data) + len(nonce) + s.key.Overhead())
		old, exists := s.sizes[m.ID]
		if (!exists && len(s.sizes) >= mailCountLimit) || s.used-old+size > mailLimit() {
			if !s.full {
				s.record("邮件归档配额不足，请清理邮件或调整配额", len(s.sizes))
			}
			s.full = true
			return fmt.Errorf("mail quota exceeded")
		}
		if err = atomic(name, s.key.Seal(nonce, nonce, data, []byte(s.root+name))); err != nil {
			return err
		}
		s.full = false
		s.used += size - old
		s.sizes[m.ID] = size
		if m.ID > s.cursor {
			if err = atomic("inbox.cursor", []byte(fmt.Sprintf("%s %d", s.root, m.ID))); err != nil {
				return err
			}
			s.cursor = m.ID
		}
		s.changed(m.ID, false)
		m.Text = ""
		m.searchKey = mailKey(m)
		s.items[m.ID] = m
	}
	return nil
}
func (s *inboxState) syncMail(token string) bool {
	req, err := http.NewRequest("GET", "https://mail."+s.root+"/api/mimaji-inbox?after="+strconv.FormatInt(s.cursor, 10), nil)
	if err != nil {
		return false
	}
	req.Header.Set("Authorization", "Bearer "+token)
	req.Header.Set("X-Inbox-Root", s.root)
	req.Header.Set("X-Inbox-Slot", strconv.Itoa(s.slot))
	req.Header.Set("X-Inbox-Scan", strconv.Itoa(s.scan))
	req.Header.Set("X-Inbox-Head", s.known[1])
	req.Header.Set("X-Inbox-Page", s.known[s.scan])
	resp, err := mailClient.Do(req)
	if err != nil {
		return false
	}
	defer resp.Body.Close()
	if resp.StatusCode == 409 {
		s.Lock()
		if s.consecutiveFailures%20 == 0 {
			s.record("NAS 与 Worker 邮件域配置不一致", 1)
		}
		s.Unlock()
	}
	if resp.StatusCode != 200 {
		return false
	}
	data, err := io.ReadAll(io.LimitReader(resp.Body, (8<<20)+1))
	var page struct {
		OK      bool
		Items   []letter
		Head    string
		Window  string
		Domains int
		More    bool
	}
	if err != nil || len(data) > 8<<20 || json.Unmarshal(data, &page) != nil || !page.OK || page.Items == nil {
		return false
	}
	good := make([]letter, 0, len(page.Items))
	for _, m := range page.Items {
		if validLetter(m, s.root) {
			good = append(good, m)
		}
	}
	if skipped := len(page.Items) - len(good); skipped > 0 {
		s.Lock()
		if s.consecutiveFailures%20 == 0 {
			s.record("邮件格式或域名不匹配，请核对 Worker 配置", skipped)
		}
		s.Unlock()
		return false // never acknowledge a partial or oversize page
	}
	if s.receive(good) != nil {
		s.Lock()
		if !s.full && s.consecutiveFailures%20 == 0 {
			s.record("本地归档失败，请检查存储空间和权限", len(good))
		}
		s.Unlock()
		return false
	}
	s.known[1] = page.Head
	s.known[s.scan] = page.Window
	if page.More && s.scan < 1000000 {
		s.scan++
	} else {
		s.scan = 2
	}
	if page.Domains > 1 || s.slot != 0 {
		if page.Domains < 1 {
			page.Domains = 1
		}
		if s.progress == nil {
			s.progress = map[int]mailProgress{}
		}
		s.progress[s.slot] = mailProgress{s.scan, s.known}
		s.slot = (s.slot + 1) % page.Domains
		next, ok := s.progress[s.slot]
		if !ok {
			next = mailProgress{2, map[int]string{}}
		}
		s.scan, s.known = next.scan, next.known
	}
	return true
}

// Seed once in a dedicated Docker volume. Only the verifier is logged for pairing.
func inboxCredential() (string, error) {
	token := strings.TrimSpace(os.Getenv("MIMAJI_INBOX_TOKEN"))
	if token != "" || os.Getenv("MIMAJI_INBOX_PAIR") != "1" {
		return token, nil
	}
	const name = "/run/mimaji-private/mail.key"
	b, e := os.ReadFile(name)
	if os.IsNotExist(e) {
		b = make([]byte, 32)
		rand.Read(b)
		f, e := os.OpenFile(name, os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0600)
		if e != nil {
			return "", e
		}
		_, e = f.Write(b)
		if err := f.Close(); err != nil {
			return "", err
		}
		if e != nil {
			return "", e
		}
	} else if e != nil {
		return "", e
	}
	if len(b) != 32 {
		return "", fmt.Errorf("invalid mail key")
	}
	token = fmt.Sprintf("%x", b)
	log.Printf("Inbox verifier %x", sha256.Sum256([]byte(token)))
	return token, nil
}

// Local retention must run even when the remote service cannot be paired.
func prepareLocalInbox(s *inboxState, root string, now time.Time) bool {
	if s.load(root) != nil {
		return false
	}
	s.expire(now)
	return true
}
func startInbox() {
	root := strings.ToLower(strings.TrimSpace(os.Getenv("MIMAJI_MAIL_DOMAIN")))
	token, err := inboxCredential()
	if err == nil && regexp.MustCompile("^[a-f0-9]{64}$").MatchString(token) {
		interactiveToken = token
	}
	if !domainPattern.MatchString(root) {
		if root != "" || token != "" {
			log.Print("Mail configuration incomplete; check domain and pairing")
		}
		return
	}
	if !prepareLocalInbox(&inbox, root, time.Now()) {
		inbox.key = nil
		inbox.items = map[int64]letter{}
		inbox.ids = nil
		log.Print("Mail archive unavailable")
		return
	}
	go func() {
		ticker := time.NewTicker(5 * time.Minute)
		defer ticker.Stop()
		for now := range ticker.C {
			inbox.expire(now)
		}
	}()
	if err != nil || len(token) < 32 {
		log.Print("Inbox pairing unavailable; local expiration remains active")
		return
	}
	go func() {
		for {
			if grant, e := mailVerifier(); e != nil || grant == "" {
				time.Sleep(5 * time.Second)
				continue
			}
			inbox.Lock()
			prev := inbox.revision
			inbox.Unlock()
			ok := inbox.syncMail(token)
			inbox.Lock()
			if ok {
				now := time.Now().Unix()
				if inbox.offline || inbox.lastSuccess/3600 != now/3600 {
					inbox.record("同步正常 · 当前归档", len(inbox.items))
				}
				inbox.lastSuccess = now
				inbox.consecutiveFailures = 0
			} else {
				inbox.consecutiveFailures++
				n := inbox.consecutiveFailures
				if n == 1 || n%10 == 0 {
					inbox.record("同步异常 · 连续失败", n)
				}
			}
			if ok && (inbox.offline || prev != inbox.revision) {
				log.Printf("Inbox sync OK, archived %d", len(inbox.items))
			}
			if !ok && !inbox.offline {
				log.Print("Inbox sync interrupted")
			}
			inbox.offline = !ok
			inbox.Unlock()
			if ok {
				time.Sleep(5 * time.Second)
			} else {
				time.Sleep(30 * time.Second)
			}
		}
	}()
}
func serveInbox(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Cache-Control", "no-store")
	w.Header().Set("Content-Type", "application/json")
	s := &inbox
	enc := json.NewEncoder(w)
	del := r.URL.Path == "/api/inbox/delete"
	search := r.URL.Path == "/api/inbox/search"
	batch := r.URL.Path == "/api/inbox/batch-delete"
	post := del || search || batch
	if (post && r.Method != "POST") || (!post && r.Method != "GET") {
		w.WriteHeader(405)
		return
	}
	if r.URL.Path == "/api/inbox/log" {
		s.Lock()
		logCopy := append([]string{}, s.events...)
		s.Unlock()
		enc.Encode(logCopy)
		return
	}
	if batch {
		var ids []int64
		b, e := io.ReadAll(http.MaxBytesReader(w, r.Body, 8192))
		if e != nil || json.Unmarshal(b, &ids) != nil || len(ids) < 1 || len(ids) > 200 {
			w.WriteHeader(400)
			return
		}
		s.Lock()
		code := s.removeIDs(ids, "批量删除")
		s.Unlock()
		if code != 200 {
			w.WriteHeader(code)
			return
		}
		enc.Encode(map[string]any{"ok": true, "count": len(ids)})
		return
	}
	if r.URL.Path == "/api/inbox" || search {
		q := r.URL.Query()
		if search {
			b, e := io.ReadAll(http.MaxBytesReader(w, r.Body, 1024))
			if e != nil || strings.TrimSpace(string(b)) == "" {
				w.WriteHeader(400)
				return
			}
			q.Set("filter", strings.ToLower(strings.TrimSpace(string(b))))
		} else {
			q.Del("filter")
		}
		s.Lock()
		data := s.list(q)
		s.Unlock()
		enc.Encode(data)
		return
	}
	s.Lock()
	defer s.Unlock()
	id, err := strconv.ParseInt(r.URL.Query().Get("id"), 10, 64)
	if _, ok := s.items[id]; !ok || err != nil || s.key == nil {
		w.WriteHeader(404)
		return
	}
	if del {
		if code := s.removeIDs([]int64{id}, "删除成功"); code != 200 {
			w.WriteHeader(code)
			return
		}
		enc.Encode(map[string]bool{"ok": true})
		return
	}
	m, err := s.read(id)
	if err != nil {
		w.WriteHeader(500)
		return
	}
	enc.Encode(map[string]any{"ok": true, "item": m})
}

var backupHTTP = &http.Client{Timeout: 30 * time.Second, CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}

func sendBackup(w http.ResponseWriter, r *http.Request, current []byte) {
	var cred struct{ Account, Secret string }
	if json.NewDecoder(http.MaxBytesReader(w, r.Body, 4096)).Decode(&cred) != nil {
		w.WriteHeader(400)
		return
	}
	cred.Account = strings.TrimSpace(cred.Account)
	cred.Secret = strings.TrimSpace(cred.Secret)
	if cred.Account == "" || cred.Secret == "" || strings.Contains(cred.Account, ":") {
		w.WriteHeader(400)
		return
	}
	name, method, code := uploadBackup(r.Context(), current, cred.Account, cred.Secret)
	if code != 0 {
		w.Header().Set("X-Backup-Stage", method)
		w.Header().Set("X-Backup-Status", strconv.Itoa(code))
		switch code {
		case 401, 403:
			w.WriteHeader(403)
		case 429:
			w.WriteHeader(429)
		default:
			w.WriteHeader(502)
		}
		return
	}
	w.Header().Set("Content-Type", "application/json")
	json.NewEncoder(w).Encode(map[string]any{"name": name, "bytes": len(current), "verified": true})
}

func uploadBackup(parent context.Context, current []byte, account, secret string) (string, string, int) {
	return putBackup(parent, current, account, secret, cloudName())
}
func cloudName() string {
	return "Mimaji-" + time.Now().UTC().Format("20060102-150405") + "-" + random()[:10] + ".json"
}

const davFolder = "https://dav.jianguoyun.com/dav/Mimaji/"

// An interrupted PUT may already have committed. Only count a verified copy.
func checkRemote(parent context.Context, p *pendingCopy, account, secret string) (matches bool, code int) {
	if !regexp.MustCompile("^Mimaji-[0-9]{8}-[0-9]{6}-[a-zA-Z0-9_-]{10}[.]json$").MatchString(p.Name) {
		return false, 400
	}
	ctx, cancel := context.WithTimeout(parent, 32*time.Second)
	defer cancel()
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, davFolder+p.Name, nil)
	if err != nil {
		return false, 500
	}
	req.SetBasicAuth(account, secret)
	req.Header.Set("Cache-Control", "no-cache")
	res, err := backupHTTP.Do(req)
	if err != nil {
		return false, 502
	}
	defer res.Body.Close()
	if res.StatusCode != http.StatusOK {
		return false, res.StatusCode
	}
	h := sha256.New()
	n, err := io.Copy(h, io.LimitReader(res.Body, largeLimit+1))
	if err != nil || n > largeLimit {
		return false, 502
	}
	return fmt.Sprintf("\"%x\"", h.Sum(nil)) == p.Digest, 0
}

func putBackup(parent context.Context, current []byte, account, secret, name string) (string, string, int) {
	ctx, cancel := context.WithTimeout(parent, 32*time.Second)
	defer cancel()
	for _, method := range []string{"MKCOL", "PUT"} {
		path := davFolder
		var payload io.Reader
		if method == "PUT" {
			path += name
			payload = bytes.NewReader(current)
		}
		req, err := http.NewRequestWithContext(ctx, method, path, payload)
		if err != nil {
			return "", method, 500
		}
		req.SetBasicAuth(account, secret)
		if method == "PUT" {
			req.Header.Set("Content-Type", "application/json")
			req.Header.Set("If-None-Match", "*")
		}
		res, err := backupHTTP.Do(req)
		if err != nil {
			return "", method, 502
		}
		res.Body.Close()
		code := res.StatusCode
		if code == 200 || code == 201 || code == 204 || (method == "MKCOL" && code == 405) {
			continue
		}
		return "", method, code
	}
	matches, code := checkRemote(ctx, &pendingCopy{Name: name, Digest: tag(current)}, account, secret)
	if !matches {
		if code == 0 {
			code = 502
		}
		return "", "GET", code
	}
	return name, "", 0
}

type backupEvent struct {
	At      int64  `json:"at"`
	Message string `json:"message"`
}
type backupSummary struct {
	Summary string        `json:"summary"`
	Events  []backupEvent `json:"events"`
	Failed  bool          `json:"failed"`
	Warning bool          `json:"warning"`
}
type pendingCopy struct {
	Name, Digest string
	At           int64
}
type dailyState struct {
	Owner                      string
	Digests                    map[string]string
	Warning                    string
	PendingLocal, PendingCloud *pendingCopy
	Local, Cloud               string
	LocalAt, CloudAt           int64
	Files                      []string
	Events                     []backupEvent
}

var backupReport = struct {
	sync.RWMutex
	status backupSummary
}{status: backupSummary{Summary: "未启用 NAS 定时备份", Events: []backupEvent{}}}

func publishBackup(summary string, events []backupEvent, failed bool) {
	publishBackupStatus(summary, events, failed, false)
}
func publishBackupStatus(summary string, events []backupEvent, failed, warning bool) {
	backupReport.Lock()
	defer backupReport.Unlock()
	backupReport.status = backupSummary{summary, append([]backupEvent{}, events...), failed, warning}
	if failed {
		log.Print("Backup: ", summary)
	}
}
func scheduleBackups() {
	if os.Getenv("MIMAJI_DAILY") != "1" {
		return
	}
	for {
		dailyCheck("/backups", os.Getenv("MIMAJI_AUTO_DAV") == "1", "/run/secrets/mimaji-dav.json", time.Now())
		time.Sleep(15 * time.Minute)
	}
}

var backupIDPattern = regexp.MustCompile("^[A-Za-z0-9_-]{32}$")

func claimBackupID(path, id string) ([]byte, error) {
	f, e := os.OpenFile(path, os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0600)
	if os.IsExist(e) {
		return os.ReadFile(path)
	}
	if e != nil {
		return nil, e
	}
	_, e = f.WriteString(id)
	if e == nil {
		e = f.Sync()
	}
	closeErr := f.Close()
	if e != nil {
		return nil, e
	}
	return []byte(id), closeErr
}
func backupIdentity() (string, error) {
	path := filepath.Join(dir, "backup.id")
	b, e := os.ReadFile(path)
	if os.IsNotExist(e) {
		b, e = claimBackupID(path, random())
	}
	if e != nil || !backupIDPattern.Match(b) {
		return "", fmt.Errorf("invalid backup identity")
	}
	return string(b), nil
}
func dailyCheck(folder string, cloud bool, credentialFile string, now time.Time) {
	var s dailyState
	id, err := backupIdentity()
	if err != nil {
		publishBackup("无法读取备份身份，请检查数据卷", nil, true)
		return
	}
	// A volume may be shared. Only its first claimant can rotate root copies.
	ownerPath := filepath.Join(folder, ".owner")
	owner, err := os.ReadFile(ownerPath)
	if os.IsNotExist(err) {
		// Leave existing, unowned archives intact for manual recovery.
		target := id
		if _, e := os.Stat(filepath.Join(folder, "schedule.json")); e == nil {
			var prior dailyState
			raw, _ := os.ReadFile(filepath.Join(folder, "schedule.json"))
			if json.Unmarshal(raw, &prior) != nil || (prior.PendingLocal == nil && prior.PendingCloud == nil && len(prior.Files) == 0) {
				publishBackup("备份索引异常，请核查旧卷", nil, true)
				return
			}
			if prior.Owner != id {
				target = "legacy"
			}
		}
		owner, err = claimBackupID(ownerPath, target)
	}
	if err != nil || (string(owner) != "legacy" && !backupIDPattern.Match(owner)) {
		publishBackup("无法确认备份卷归属，请检查权限与空间", nil, true)
		return
	}
	if string(owner) != id {
		folder = filepath.Join(folder, id)
		if err := os.Mkdir(folder, 0700); err != nil && !os.IsExist(err) {
			publishBackup("无法创建独立备份目录", nil, true)
			return
		}
		if fi, e := os.Lstat(folder); e != nil || !fi.IsDir() {
			publishBackup("独立备份目录异常", nil, true)
			return
		}
	}
	const index = "schedule.json"
	raw, err := os.ReadFile(filepath.Join(folder, index))
	if (err == nil && json.Unmarshal(raw, &s) != nil) || (err != nil && !os.IsNotExist(err)) {
		publishBackup("无法读取备份索引，请检查备份卷", nil, true)
		return
	}
	if err == nil && s.Owner != id {
		publishBackup("索引身份不匹配，已停止轮转", nil, true)
		return
	}
	s.Owner = id
	if s.Digests == nil {
		s.Digests = make(map[string]string)
	}
	vault, e := os.ReadFile(filepath.Join(dir, "vault.json"))
	if os.IsNotExist(e) {
		publishBackup("等待首次保存密码库", s.Events, false)
		return
	}
	if e != nil || !valid(vault) {
		publishBackup("无法读取有效密码库，未执行备份", s.Events, true)
		return
	}
	stamp := now.UnixMilli()
	digest := tag(vault)
	changed := false
	add := func(msg string) {
		changed = true
		s.Events = append([]backupEvent{{stamp, msg}}, s.Events...)
		if len(s.Events) > 60 {
			s.Events = s.Events[:60]
		}
	}
	saveIndex := func() bool {
		data, _ := json.Marshal(s)
		if atomicAt(folder, index, data) != nil {
			publishBackup("无法保存备份索引，请检查空间", s.Events, true)
			return false
		}
		changed = false
		return true
	}
	// Record intent before writing a file. Resume even if the live vault changed.
	if p := s.PendingLocal; p != nil {
		if !isDailyName(p.Name) {
			publishBackup("备份索引异常", s.Events, true)
			return
		}
		b, err := os.ReadFile(filepath.Join(folder, p.Name))
		if err == nil && tag(b) == p.Digest {
			s.Files = append([]string{p.Name}, s.Files...)
			s.Digests[p.Name] = p.Digest
			s.Local, s.LocalAt = p.Digest, p.At
			add("已核对未完成的本地备份 · " + p.Name)
		} else if err == nil {
			// Leave the invalid file untouched, but do not let it block all future backups.
			add("未完成的本地备份校验失败，已保留供核查 · " + p.Name)
		} else if !os.IsNotExist(err) {
			publishBackup("待确认的本地备份无法读取", s.Events, true)
			return
		}
		s.PendingLocal = nil
		changed = true
	}
	const day = 86400000
	localOK := false
	verified := make([]string, 0, len(s.Files))
	seen := map[string]bool{}
	for i, name := range s.Files {
		if !isDailyName(name) || seen[name] || s.Digests[name] == "" {
			publishBackup("备份索引异常，已停止轮转", s.Events, true)
			return
		}
		seen[name] = true
		data, e := os.ReadFile(filepath.Join(folder, name))
		if e != nil && !os.IsNotExist(e) {
			publishBackup("历史备份无法读取，已停止轮转", s.Events, true)
			return
		}
		if e != nil || tag(data) != s.Digests[name] {
			s.Warning = "曾有备份缺失或损坏，请核查记录"
			add(s.Warning + " · " + name)
			delete(s.Digests, name)
			continue
		}
		verified = append(verified, name)
		if i == 0 {
			localOK = s.Local == s.Digests[name]
		}
	}
	s.Files = verified
	if !localOK && s.Local != "" {
		s.Local = ""
		s.LocalAt = 0
		add("正在补写当前密码库")
	}
	if s.LocalAt > stamp {
		localOK = false
		add("检测到系统时间回拨，重新备份")
	}
	if !localOK || (s.Local != digest && (stamp-s.LocalAt >= day || s.LocalAt == 0)) {
		name := "vault-" + now.UTC().Format("20060102-150405") + "-" + random()[:12] + ".json"
		s.PendingLocal = &pendingCopy{name, digest, stamp}
		if !saveIndex() {
			return
		}
		dst := filepath.Join(folder, name)
		if atomicAt(folder, name, vault) != nil {
			publishBackup("本地备份失败，请检查权限与剩余空间", s.Events, true)
			return
		}
		b, err := os.ReadFile(dst)
		if err != nil || !bytes.Equal(b, vault) {
			publishBackup("本地备份读回校验失败", s.Events, true)
			return
		}
		s.Files = append([]string{name}, s.Files...)
		s.PendingLocal = nil
		s.Digests[name] = digest
		s.Local = digest
		s.LocalAt = stamp
		add("本地校验通过 · " + name)
	}
	summary := "本地自动备份已开启 · 仅保留最近 30 份"
	failed := false
	cloudDue := func() bool { return s.Cloud != digest && (stamp-s.CloudAt >= day || s.CloudAt == 0) }
	if cloud {
		summary = "本地与坚果云自动备份已开启"
		if s.PendingCloud != nil || cloudDue() {
			var cred struct{ Account, Secret string }
			b, err := os.ReadFile(credentialFile)
			if err != nil || json.Unmarshal(b, &cred) != nil || strings.TrimSpace(cred.Account) == "" || strings.Contains(cred.Account, ":") || strings.TrimSpace(cred.Secret) == "" {
				failed = true
				summary = "坚果云凭据缺失或无效，请检查挂载"
			} else {
				stage, code := "GET", 0
				var name string
				if p := s.PendingCloud; p != nil {
					var matches bool
					matches, code = checkRemote(context.Background(), p, cred.Account, cred.Secret)
					switch {
					case matches:
						s.Cloud, s.CloudAt = p.Digest, p.At
						add("已核对未完成的云备份 · " + p.Name)
					case code == http.StatusNotFound:
						// Reuse the conditional PUT target in case the GET was stale.
						if p.Digest == digest {
							name = p.Name
						}
						code = 0
					case code == 0:
						add("云端同名文件内容不同，已保留原文件 · " + p.Name)
					}
					if code == 0 {
						s.PendingCloud = nil
						changed = true
					}
				}
				if code == 0 && cloudDue() {
					if name == "" {
						name = cloudName()
					}
					s.PendingCloud = &pendingCopy{name, digest, stamp}
					if !saveIndex() {
						return
					}
					_, stage, code = putBackup(context.Background(), vault, cred.Account, cred.Secret, name)
					if code == 0 {
						s.Cloud, s.CloudAt = digest, stamp
						add(fmt.Sprintf("坚果云读回校验通过 · %d 字节 · %s", len(vault), name))
					}
					// A rejected PUT or missing response is reconciled by GET on the next check.
					if code == 0 || stage == "MKCOL" {
						s.PendingCloud = nil
					}
				}
				if code != 0 {
					failed = true
					summary = fmt.Sprintf("坚果云 %s 失败（%d），15 分钟后重试", stage, code)
				}
			}
			if failed {
				add(summary)
			}
		}
	}
	for len(s.Files) > 30 {
		old := s.Files[len(s.Files)-1]
		if !isDailyName(old) || old == s.Files[0] {
			failed = true
			summary = "备份索引异常，已停止清理"
			break
		}
		if e := os.Remove(filepath.Join(folder, old)); e != nil && !os.IsNotExist(e) {
			failed = true
			summary = "清理旧备份失败"
			break
		}
		delete(s.Digests, old)
		s.Files = s.Files[:len(s.Files)-1]
		changed = true
	}
	if changed && !saveIndex() {
		return
	}
	summary += fmt.Sprintf(" · 已校验 %d 份", len(s.Files))
	if string(owner) == "legacy" {
		summary += " · 旧卷已隔离，请人工核查历史副本"
	}
	if s.Warning != "" {
		summary += " · " + s.Warning
	}
	publishBackupStatus(summary, s.Events, failed, s.Warning != "" || string(owner) == "legacy")
}
func isDailyName(name string) bool {
	return regexp.MustCompile("^vault-[0-9]{8}-[0-9]{6}-[a-zA-Z0-9_-]{12}[.]json$").MatchString(name)
}

const mailLifetime = 7 * 24 * time.Hour

var mailZone = time.FixedZone("UTC+8", 8*3600)

func expiredMail(m letter, now time.Time) bool {
	raw := strings.TrimSpace(m.Date)
	var received time.Time
	if n, e := strconv.ParseInt(raw, 10, 64); e == nil && n > 0 {
		switch len(raw) {
		case 10:
			received = time.Unix(n, 0)
		case 13:
			received = time.UnixMilli(n)
		}
	} else {
		for _, layout := range []string{time.RFC3339Nano, "2006-01-02 15:04:05Z07:00", "2006-01-02 15:04:05", "2006-01-02T15:04:05", time.RFC1123Z} {
			if t, e := time.ParseInLocation(layout, raw, mailZone); e == nil {
				received = t
				break
			}
		}
	}
	if received.IsZero() || received.After(now) {
		received = m.archived
	}
	return !received.IsZero() && received.Before(now.Add(-mailLifetime))
}
func (s *inboxState) expire(now time.Time) {
	s.Lock()
	defer s.Unlock()
	var ids []int64
	for i := len(s.ids) - 1; i >= 0; i-- {
		id := s.ids[i]
		if expiredMail(s.items[id], now) {
			ids = append(ids, id)
		}
	}
	s.removeIDs(ids, "自动清理超过七天的归档")
}

// Caller holds the archive lock. Validate the complete selection before committing.
func (s *inboxState) removeIDs(ids []int64, label string) int {
	if len(ids) > 0 {
		seen := map[int64]bool{}
		for _, id := range ids {
			if id <= 0 || seen[id] {
				return 400
			}
			if _, ok := s.items[id]; !ok {
				return 404
			}
			seen[id] = true
		}
		for _, id := range ids {
			s.history.Deleted[id] = true
		}
		if s.commitDeletions(ids) != nil {
			for _, id := range ids {
				delete(s.history.Deleted, id)
			}
			s.record("删除失败，保留原邮件", len(ids))
			return 500
		}
		for _, id := range ids {
			delete(s.items, id)
			s.changed(id, true)
			s.retryUnlink[id] = true
		}
		s.record(label, len(ids))
	}
	for id := range s.retryUnlink {
		if err := os.Remove(filepath.Join(dir, s.filename(id))); err == nil || os.IsNotExist(err) {
			s.used -= s.sizes[id]
			delete(s.sizes, id)
			s.full = false
			delete(s.retryUnlink, id)
		}
	}
	if len(s.retryUnlink) > 0 {
		s.record("清理文件待重试", len(s.retryUnlink))
	}
	return 200
}

// Only serve the newest file for a known client from the read-only mount.
func mobileUpdate(w http.ResponseWriter, r *http.Request, dir string) {
	w.Header().Set("Cache-Control", "private, no-store")
	if r.Method != "GET" {
		w.WriteHeader(405)
		return
	}
	prefix, suffix := "Mimaji-iOS-", "-unsigned.ipa"
	switch r.URL.Query().Get("platform") {
	case "android":
		prefix, suffix = "Mimaji-", ".apk"
	case "ios":
	case "autofill":
		suffix = "-AutoFill-unsigned.ipa"
	default:
		w.WriteHeader(400)
		return
	}
	entries, err := os.ReadDir(dir)
	if err != nil {
		w.WriteHeader(503)
		return
	}
	name, version, code := "", "", 0
	for _, entry := range entries {
		n := entry.Name()
		if !entry.Type().IsRegular() || !strings.HasPrefix(n, prefix) || !strings.HasSuffix(n, suffix) {
			continue
		}
		v := strings.TrimSuffix(strings.TrimPrefix(n, prefix), suffix)
		var a, b, c int
		if _, err := fmt.Sscanf(v, "%d.%d.%d", &a, &b, &c); err != nil || a < 1 || a > 999 || b < 0 || b > 99 || c < 0 || c > 99 || fmt.Sprintf("%d.%d.%d", a, b, c) != v {
			continue
		}
		if k := 10000*a + 100*b + c; k > code {
			name, version, code = n, v, k
		}
	}
	if name == "" {
		if r.URL.Query().Has("download") {
			w.WriteHeader(404)
			return
		}
		w.Header().Set("Content-Type", "application/json")
		io.WriteString(w, "{}")
		return
	}
	f, err := os.Open(filepath.Join(dir, name))
	if err != nil {
		w.WriteHeader(503)
		return
	}
	defer f.Close()
	info, err := f.Stat()
	if err != nil || !info.Mode().IsRegular() || info.Size() < 1 || info.Size() > 128<<20 {
		w.WriteHeader(503)
		return
	}
	if r.URL.Query().Has("download") {
		if r.URL.Query().Get("download") != name {
			w.WriteHeader(404)
			return
		}
		w.Header().Set("Content-Type", "application/octet-stream")
		http.ServeContent(w, r, name, info.ModTime(), f)
		return
	}
	h := sha256.New()
	if n, err := io.Copy(h, f); err != nil || n != info.Size() {
		w.WriteHeader(503)
		return
	}
	w.Header().Set("Content-Type", "application/json")
	json.NewEncoder(w).Encode(map[string]any{"name": name, "version": version, "code": code, "size": info.Size(), "sha256": fmt.Sprintf("%x", h.Sum(nil))})
}
