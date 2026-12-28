package main

import (
	"bytes"
	"os"
	"testing"
	"time"
)

// Synthetic requests against an isolated temporary store. No listening socket.
func TestSoak(t *testing.T) {
	duration := time.Duration(0)
	if os.Getenv("MIMAJI_SOAK_24H") == "1" {
		duration = 24 * time.Hour
	}
	c := testSession(t)
	etag := "*"
	start := time.Now()
	for n := 0; ; n++ {
		body := sampleBox(byte(n%250 + 1))
		w := requestVault(c, "PUT", body, etag)
		if w.Code != 204 {
			t.Fatal(n, w.Code)
		}
		etag = tag(body)
		get := requestVault(c, "GET", nil, "")
		if get.Code != 200 || !bytes.Equal(get.Body.Bytes(), body) || get.Header().Get("ETag") != etag {
			t.Fatal("readback", n)
		}
		if requestVault(c, "GET", nil, etag).Code != 304 {
			t.Fatal("cache", n)
		}
		if requestVault(c, "PUT", sampleBox(255), tag(sampleBox(254))).Code != 412 {
			t.Fatal("conflict", n)
		}
		if n == 0 || n%100 == 99 {
			t.Logf("cycles=%d elapsed=%s", n+1, time.Since(start))
		}
		if duration == 0 {
			if n == 2499 {
				return
			}
		} else if time.Since(start) >= duration {
			return
		} else {
			time.Sleep(30 * time.Second)
		}
	}
}
