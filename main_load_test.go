package main

import (
	"bytes"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"sync"
	"testing"
	"time"
)

func TestLoadReview(t *testing.T) {
	c := testSession(t)
	start := time.Now()
	state := &inboxState{}
	if err := state.load("example.org"); err != nil {
		t.Fatal(err)
	}
	batch := make([]letter, 10000)
	for i := range batch {
		batch[i] = letter{ID: int64(i + 1), To: "test@example.org", Text: fmt.Sprintf("body%d", i)}
	}
	if err := state.receive(batch); err != nil {
		t.Fatal(err)
	}
	state = &inboxState{}
	if err := state.load("example.org"); err != nil || len(state.items) != 10000 {
		t.Fatal("reload", err)
	}
	for i := range batch {
		r, err := state.read(int64(i + 1))
		if err != nil || r.Text != batch[i].Text {
			t.Fatal(i)
		}
	}
	t.Log("10000 archived, reopened and compared", time.Since(start))
	data := sampleBox(1)
	if requestVault(c, "PUT", data, "*").Code != 204 {
		t.Fatal("init")
	}
	start = time.Now()
	for round := 0; round < 100; round++ {
		var wg sync.WaitGroup
		winners := make(chan []byte, 5)
		for i := 0; i < 5; i++ {
			wg.Add(1)
			go func(next []byte) {
				defer wg.Done()
				w := requestVault(c, "PUT", next, tag(data))
				if w.Code == 204 {
					winners <- next
				} else if w.Code != 412 {
					t.Error(w.Code)
				}
			}(sampleBox(byte(2 + round%2*5 + i)))
		}
		wg.Wait()
		close(winners)
		if len(winners) != 1 {
			t.Fatal("concurrent overwrite")
		}
		data = <-winners
		if !bytes.Equal(data, requestVault(c, "GET", nil, "").Body.Bytes()) {
			t.Fatal("readback")
		}
	}
	t.Log("100 rounds of five concurrent writers", time.Since(start))
	old, _ := filepath.Glob(filepath.Join(dir, "previous-*.json"))
	if len(old) != 10 {
		t.Fatal("snapshot count")
	}
	if os.Getenv("MIMAJI_FAULT_TEST") == "1" {
		if err := os.Chmod(dir, 0500); err != nil {
			t.Fatal(err)
		}
		w := requestVault(c, "PUT", sampleBox(50), tag(data))
		os.Chmod(dir, 0700)
		if w.Code != 500 || !bytes.Equal(data, requestVault(c, "GET", nil, "").Body.Bytes()) {
			t.Fatal("read-only write")
		}
	}
}
func TestUploadCap(t *testing.T) {
	c := testSession(t)
	t.Setenv("MIMAJI_LARGE_VAULT", "")
	if uploadLimit() != limit {
		t.Fatal()
	}
	r := httptest.NewRequest("PUT", "/api/vault", bytes.NewReader(make([]byte, limit+1)))
	r.Header.Set("X-Mimaji", "1")
	r.AddCookie(c)
	w := httptest.NewRecorder()
	api(w, r)
	if w.Code != http.StatusRequestEntityTooLarge {
		t.Fatal(w.Code)
	}
	t.Setenv("MIMAJI_LARGE_VAULT", "1")
	if uploadLimit() != 40<<20 {
		t.Fatal()
	}
}
