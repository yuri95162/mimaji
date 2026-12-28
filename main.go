package main

import (
	"bytes"
	"crypto/aes"
	"crypto/cipher"
	"crypto/rand"
	"crypto/sha256"
	"crypto/subtle"
	"embed"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"io"
	"io/fs"
	"log"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"regexp"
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
var failures []time.Time

const limit = 16 << 20

func random() string {
	b := make([]byte, 24)
	rand.Read(b)
	return base64.RawURLEncoding.EncodeToString(b)
}
func atomic(name string, b []byte) error {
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
		d.Sync()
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
	code = os.Getenv("MIMAJI_ACCESS")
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
func api(w http.ResponseWriter, r *http.Request) {
	fail := func(status int) { http.Error(w, http.StatusText(status), status) }
	if r.Header.Get("X-Mimaji") != "1" || r.Header.Get("Sec-Fetch-Site") == "cross-site" {
		fail(403)
		return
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
		for len(failures) > 0 && now.Sub(failures[0]) > time.Minute {
			failures = failures[1:]
		}
		if len(failures) >= 10 {
			fail(429)
			return
		}
		data, err := io.ReadAll(http.MaxBytesReader(w, r.Body, 512))
		if err != nil || subtle.ConstantTimeCompare(data, []byte(code)) != 1 {
			failures = append(failures, now)
			fail(401)
			return
		}
		delete(sessions, sid)
		id := random()
		sessions[id] = now.Add(7 * 24 * time.Hour)
		cookie(id, 604800)
		w.WriteHeader(204)
		return
	}
	if _, ok := sessions[sid]; !ok {
		fail(401)
		return
	}
	if r.URL.Path == "/api/inbox" || r.URL.Path == "/api/inbox/detail" || r.URL.Path == "/api/inbox/delete" {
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
		delete(sessions, sid)
		cookie("", -1)
		w.WriteHeader(204)
		return
	}
	if r.URL.Path != "/api/vault" {
		fail(404)
		return
	}
	current, err := os.ReadFile(filepath.Join(dir, "vault.json"))
	missing := os.IsNotExist(err)
	if !missing && (err != nil || !valid(current)) {
		fail(500)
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
		b, e := io.ReadAll(http.MaxBytesReader(w, r.Body, limit))
		if e != nil {
			fail(413)
			return
		}
		if !valid(b) {
			fail(400)
			return
		}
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
			os.Remove(old[0])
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
	root, _ := fs.Sub(files, "public")
	static := http.FileServer(http.FS(root))
	handler := http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		h := w.Header()
		h.Set("Cache-Control", "no-store")
		h.Set("X-Content-Type-Options", "nosniff")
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
	log.Println("Mimaji 1.1.4", s.Addr)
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
	ID      int64  `json:"id"`
	To      string `json:"to"`
	From    string `json:"from"`
	Subject string `json:"subject"`
	Date    string `json:"date"`
	Code    string `json:"code"`
	Text    string `json:"text,omitempty"`
}
type inboxState struct {
	sync.Mutex
	key     cipher.AEAD
	root    string
	cursor  int64
	offline bool
	items   map[int64]letter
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
	s.items = map[int64]letter{}
	s.cursor = 0
	s.offline = true
	b, err := os.ReadFile(filepath.Join(dir, "inbox.key"))
	if os.IsNotExist(err) {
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
	files, err := os.ReadDir(dir)
	if err != nil {
		return err
	}
	for _, f := range files {
		var id int64
		if _, err := fmt.Sscanf(f.Name(), "inbox-%d.bin", &id); err != nil || s.filename(id) != f.Name() {
			continue
		}
		m, err := s.read(id)
		if err != nil || m.ID != id {
			return fmt.Errorf("inbox integrity error")
		}
		m.Text = ""
		s.items[id] = m
	}
	return nil
}
func (s *inboxState) receive(batch []letter) error {
	s.Lock()
	defer s.Unlock()
	for _, m := range batch {
		if m.ID <= s.cursor {
			continue
		}
		_, domain, ok := strings.Cut(strings.ToLower(m.To), "@")
		if !ok || (domain != s.root && !strings.HasSuffix(domain, "."+s.root)) {
			return fmt.Errorf("wrong domain")
		}
		data, err := json.Marshal(m)
		if err != nil {
			return err
		}
		nonce := make([]byte, s.key.NonceSize())
		rand.Read(nonce)
		name := s.filename(m.ID)
		if err = atomic(name, s.key.Seal(nonce, nonce, data, []byte(s.root+name))); err != nil {
			return err
		}
		if err = atomic("inbox.cursor", []byte(fmt.Sprintf("%s %d", s.root, m.ID))); err != nil {
			return err
		}
		s.cursor = m.ID
		m.Text = ""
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
	resp, err := mailClient.Do(req)
	if err != nil {
		return false
	}
	defer resp.Body.Close()
	if resp.StatusCode != 200 {
		return false
	}
	data, err := io.ReadAll(io.LimitReader(resp.Body, 4<<20))
	var page struct {
		OK    bool
		Items []letter
	}
	if err != nil || json.Unmarshal(data, &page) != nil || !page.OK || page.Items == nil {
		return false
	}
	return s.receive(page.Items) == nil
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
func startInbox() {
	root := strings.ToLower(strings.TrimSpace(os.Getenv("MIMAJI_MAIL_DOMAIN")))
	token, err := inboxCredential()
	if err != nil {
		log.Print("Inbox pairing unavailable")
		return
	}
	if len(token) < 32 || !domainPattern.MatchString(root) {
		return
	}
	if inbox.load(root) != nil {
		inbox.key = nil
		log.Print("Mail archive unavailable")
		return
	}
	go func() {
		for {
			prev := inbox.cursor
			ok := inbox.syncMail(token)
			inbox.Lock()
			if ok && (inbox.offline || prev != inbox.cursor) {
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
	s.Lock()
	defer s.Unlock()
	enc := json.NewEncoder(w)
	del := r.URL.Path == "/api/inbox/delete"
	if (del && r.Method != "POST") || (!del && r.Method != "GET") {
		w.WriteHeader(405)
		return
	}
	if r.URL.Path == "/api/inbox" {
		list := []letter{}
		for _, m := range s.items {
			list = append(list, m)
		}
		sort.Slice(list, func(i, j int) bool { return list[i].ID > list[j].ID })
		enc.Encode(map[string]any{"ok": true, "items": list, "configured": s.key != nil, "offline": s.offline})
		return
	}
	id, err := strconv.ParseInt(r.URL.Query().Get("id"), 10, 64)
	if _, ok := s.items[id]; !ok || err != nil || s.key == nil {
		w.WriteHeader(404)
		return
	}
	if del {
		if id > s.cursor || os.Remove(filepath.Join(dir, s.filename(id))) != nil {
			w.WriteHeader(500)
			return
		}
		delete(s.items, id)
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
