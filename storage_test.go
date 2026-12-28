package main

import (
	"bytes"
	"encoding/base64"
	"encoding/json"
	"os"
	"path/filepath"
	"testing"
)

func TestSmallVolume(t *testing.T) {
	if os.Getenv("MIMAJI_TMPFS_TEST") != "1" {
		t.Skip("only for an isolated 2 MiB tmpfs")
	}
	c := testSession(t)
	initial := sampleBox(1)
	if requestVault(c, "PUT", initial, "*").Code != 204 {
		t.Fatal("initial")
	}
	var b Box
	json.Unmarshal(initial, &b)
	b.CT = base64.StdEncoding.EncodeToString(bytes.Repeat([]byte{7}, 2<<20))
	next, _ := json.Marshal(b)
	if !valid(next) {
		t.Fatal("fixture")
	}
	if code := requestVault(c, "PUT", next, tag(initial)).Code; code != 500 {
		t.Fatal("expected storage failure", code)
	}
	initStore()
	if !bytes.Equal(initial, requestVault(c, "GET", nil, "").Body.Bytes()) {
		t.Fatal("lost committed version")
	}
	if left, _ := filepath.Glob(filepath.Join(dir, ".write-*")); len(left) > 0 {
		t.Fatal("unreleased temp file")
	}
	if requestVault(c, "PUT", sampleBox(2), tag(initial)).Code != 204 {
		t.Fatal("retry")
	}
}
