// Offline volume recovery tool. No network, no server session or pairing keys.
package main

import (
	"archive/zip"
	"bytes"
	"crypto/aes"
	"crypto/cipher"
	"crypto/pbkdf2"
	"crypto/rand"
	"crypto/sha256"
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"regexp"
	"strings"
)

const magic = "MIMAJI-RECOVERY-1\n"
const capBytes = 512 << 20

var allowed = regexp.MustCompile("^(vault[.]json|previous-[0-9]+[.]json|inbox[.](key|history|events|cursor)|inbox-[0-9]+[.]bin)$")

func check(err error) {
	if err != nil {
		panic(err)
	}
}
func readFile(file string) []byte {
	st, e := os.Lstat(file)
	check(e)
	if !st.Mode().IsRegular() || st.Size() > capBytes {
		panic("not a regular file or over 512 MiB")
	}
	f, e := os.Open(file)
	check(e)
	defer f.Close()
	b, e := io.ReadAll(io.LimitReader(f, capBytes+1))
	check(e)
	if len(b) > capBytes {
		panic("too large")
	}
	return b
}
func writeNew(file string, b []byte) {
	f, e := os.OpenFile(file, os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0600)
	check(e)
	complete := false
	defer func() {
		f.Close()
		if !complete {
			os.Remove(file)
		}
	}()
	_, e = f.Write(b)
	check(e)
	check(f.Sync())
	check(f.Close())
	complete = true
}
func aead(pass string, salt []byte) cipher.AEAD {
	key, e := pbkdf2.Key(sha256.New, pass, salt, 600000, 32)
	check(e)
	block, e := aes.NewCipher(key)
	check(e)
	g, e := cipher.NewGCMWithRandomNonce(block)
	check(e)
	return g
}
func inventory(dir string) map[string][32]byte {
	files, e := os.ReadDir(dir)
	check(e)
	result := map[string][32]byte{}
	var size int64
	for _, f := range files {
		if !allowed.MatchString(f.Name()) {
			continue
		}
		st, e := f.Info()
		check(e)
		size += st.Size()
		if size > capBytes {
			panic("source exceeds 512 MiB")
		}
		result[f.Name()] = sha256.Sum256(readFile(filepath.Join(dir, f.Name())))
	}
	if _, ok := result["vault.json"]; !ok {
		panic("missing vault.json")
	}
	if _, ok := result["inbox.key"]; !ok {
		for n := range result {
			if len(n) > 5 && n[:5] == "inbox" {
				panic("missing inbox.key")
			}
		}
	}
	return result
}
func backup(dir, file, pass string) {
	before := inventory(dir)
	var buf bytes.Buffer
	z := zip.NewWriter(&buf)
	for n, h := range before {
		data := readFile(filepath.Join(dir, n))
		if sha256.Sum256(data) != h {
			panic("source changed")
		}
		header := &zip.FileHeader{Name: n, Method: zip.Store}
		if strings.HasPrefix(n, "inbox-") {
			// The NAS uses mtime when the sender supplied no usable date.
			st, err := os.Stat(filepath.Join(dir, n))
			check(err)
			header.Modified = st.ModTime().UTC()
		}
		w, e := z.CreateHeader(header)
		check(e)
		_, e = w.Write(data)
		check(e)
	}
	check(z.Close())
	after := inventory(dir)
	if len(before) != len(after) {
		panic("source changed")
	}
	for n, h := range before {
		if after[n] != h {
			panic("source changed")
		}
	}
	header := make([]byte, len(magic)+16)
	copy(header, magic)
	rand.Read(header[len(magic):])
	payload := aead(pass, header[len(magic):]).Seal(nil, nil, buf.Bytes(), header)
	if len(header)+len(payload) > capBytes {
		panic("archive exceeds 512 MiB")
	}
	writeNew(file, append(header, payload...))
}
func restore(file, dir, pass string, verify bool) {
	b := readFile(file)
	off := len(magic) + 16
	if len(b) < off+28 || string(b[:len(magic)]) != magic {
		panic("invalid archive")
	}
	raw, e := aead(pass, b[len(magic):off]).Open(nil, nil, b[off:], b[:off])
	check(e)
	z, e := zip.NewReader(bytes.NewReader(raw), int64(len(raw)))
	check(e)
	seen := map[string]bool{}
	for _, f := range z.File {
		if !allowed.MatchString(f.Name) || seen[f.Name] || f.Method != zip.Store {
			panic("unexpected entry")
		}
		seen[f.Name] = true
	}
	if !seen["vault.json"] {
		panic("missing vault")
	}

	var total uint64
	if !seen["inbox.key"] {
		for name := range seen {
			if len(name) > 5 && name[:5] == "inbox" {
				panic("missing inbox.key")
			}
		}
	}
	for _, f := range z.File {
		if f.UncompressedSize64 > capBytes-total {
			panic("archive too large")
		}
		total += f.UncompressedSize64
		r, e := f.Open()
		check(e)
		data, e := io.ReadAll(r)
		r.Close()
		check(e)
		if uint64(len(data)) != f.UncompressedSize64 {
			panic("size mismatch")
		}
	}
	if verify {
		return
	}
	check(os.Mkdir(dir, 0700))
	for _, f := range z.File {
		r, e := f.Open()
		check(e)
		data, e := io.ReadAll(r)
		r.Close()
		check(e)
		target := filepath.Join(dir, f.Name)
		writeNew(target, data)
		// Legacy archives have no ZIP date. Keep their previous fallback.
		if strings.HasPrefix(f.Name, "inbox-") && f.ModifiedDate != 0 {
			check(os.Chtimes(target, f.Modified, f.Modified))
		}
	}
	inventory(dir)
}
func run(args []string, pass string) (err error) {
	defer func() {
		if x := recover(); x != nil {
			err = fmt.Errorf("recovery stopped: %v", x)
		}
	}()
	if len(args) == 2 && args[0] == "verify" && len(pass) >= 16 {
		restore(args[1], "", pass, true)
		return nil
	}
	if len(args) != 3 || len(pass) < 16 {
		return errors.New("use backup DATA NEWFILE or verify FILE or restore FILE NEWDIR; supply a recovery password of 16+ bytes via stdin")
	}
	switch args[0] {
	case "backup":
		backup(args[1], args[2], pass)
	case "restore":
		restore(args[1], args[2], pass, false)
	default:
		return errors.New("unknown action")
	}
	return nil
}
func main() {
	raw, e := io.ReadAll(io.LimitReader(os.Stdin, 4097))
	if e != nil || len(raw) > 4096 {
		fmt.Fprintln(os.Stderr, "invalid input")
		os.Exit(1)
	}
	if e := run(os.Args[1:], string(bytes.TrimRight(raw, "\r\n"))); e != nil {
		fmt.Fprintln(os.Stderr, e)
		os.Exit(1)
	}
	fmt.Println("OK")
}
