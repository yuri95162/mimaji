package main

import (
	"bytes"
	"os"
	"path/filepath"
	"testing"
	"time"
)

func TestRoundTrip(t *testing.T) {
	dir := t.TempDir()
	path := func(n string) string { return filepath.Join(dir, n) }
	pass := "synthetic-pass-12345"
	for _, n := range []string{"vault.json", "previous-1.json", "inbox.key", "inbox-5.bin", "inbox.history", "inbox.cursor", "inbox.events", "access.txt", "mail.key"} {
		writeNew(path(n), []byte("synthetic-"+n))
	}
	old := time.Now().Add(-8 * 24 * time.Hour).Truncate(time.Second)
	if err := os.Chtimes(path("inbox-5.bin"), old, old); err != nil {
		t.Fatal(err)
	}
	file := path("test.mmj")
	target := path("out")
	if e := run([]string{"backup", dir, file}, pass); e != nil {
		t.Fatal(e)
	}
	if err := run([]string{"verify", file}, pass); err != nil {
		t.Fatal(err)
	}
	b := readFile(file)
	if bytes.Contains(b, []byte("synthetic")) {
		t.Fatal("cleartext")
	}
	if run([]string{"restore", file, target}, pass+"x") == nil {
		t.Fatal("wrong password")
	}
	if e := run([]string{"restore", file, target}, pass); e != nil {
		t.Fatal(e)
	}
	st, err := os.Stat(filepath.Join(target, "inbox-5.bin"))
	if err != nil || !st.ModTime().Equal(old) {
		t.Fatalf("mail archive time lost: %v, %v", st, err)
	}
	for n, h := range inventory(dir) {
		if inventory(target)[n] != h {
			t.Fatal(n)
		}
	}
	files, _ := os.ReadDir(target)
	if len(files) != 7 {
		t.Fatal("unexpected file")
	}
	if run([]string{"restore", file, target}, pass) == nil {
		t.Fatal("overwrite")
	}
	b[len(b)-1] ^= 1
	writeNew(path("bad"), b)
	if run([]string{"verify", path("bad")}, pass) == nil {
		t.Fatal("verify invalid")
	}
	if run([]string{"restore", path("bad"), path("badout")}, pass) == nil {
		t.Fatal("tamper")
	}
}
