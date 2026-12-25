package main

import (
	"bufio"
	"context"
	"crypto/tls"
	"crypto/x509"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"sync/atomic"
	"testing"
)

func TestIsQuestPath(t *testing.T) {
	for path, want := range map[string]bool{
		"/api/v9/quests":                    true,
		"/api/v10/quests/@me":               true,
		"/api/v9/quests/@me/claimed":        true,
		"/api/v9/quests/123/video-progress": true,
		"/api/quests/@me":                   true,
		"/api/v9/questsfoo":                 false,
		"/api/v9/users/@me":                 false,
		"/api/v9/channels/1/quests":         false,
		"/quests":                           false,
	} {
		if got := isQuestPath(path); got != want {
			t.Errorf("isQuestPath(%q) = %v, want %v", path, got, want)
		}
	}
}

func testCA(t *testing.T) (*authority, string) {
	t.Helper()
	dir := t.TempDir()
	ca, err := loadOrCreateCA(filepath.Join(dir, "ca.pem"), filepath.Join(dir, "ca.key"))
	if err != nil {
		t.Fatal(err)
	}
	return ca, dir
}

// harness is a proxy whose every outgoing connection lands on one local server.
type harness struct {
	client *http.Client
	addr   string
}

func newHarness(t *testing.T, upstreamAddr string) harness {
	t.Helper()
	ca, _ := testCA(t)
	dial := func(ctx context.Context, network, _ string) (net.Conn, error) {
		return (&net.Dialer{}).DialContext(ctx, network, upstreamAddr)
	}
	p := newProxy(ca, &tls.Config{InsecureSkipVerify: true}, dial)
	go func() { _ = p.serveIntercepted() }()
	front := httptest.NewServer(p)
	t.Cleanup(front.Close)

	roots := x509.NewCertPool()
	roots.AddCert(ca.cert)
	proxyURL, _ := url.Parse(front.URL)
	client := &http.Client{Transport: &http.Transport{
		Proxy:             http.ProxyURL(proxyURL),
		TLSClientConfig:   &tls.Config{RootCAs: roots},
		ForceAttemptHTTP2: true,
	}}
	t.Cleanup(client.CloseIdleConnections)
	return harness{client: client, addr: front.Listener.Addr().String()}
}

func TestQuestsAnsweredLocallyAndTheRestRelayed(t *testing.T) {
	var upstreamHits atomic.Int32
	upstream := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		upstreamHits.Add(1)
		body, _ := io.ReadAll(r.Body)
		w.Header().Set("X-Seen-Auth", r.Header.Get("Authorization"))
		w.Header().Set("X-Seen-Forwarded", r.Header.Get("X-Forwarded-For"))
		w.WriteHeader(http.StatusTeapot)
		_, _ = w.Write(append([]byte(r.Host+r.URL.RequestURI()+" "), body...))
	}))
	defer upstream.Close()
	h := newHarness(t, upstream.Listener.Addr().String())

	resp, err := h.client.Get("https://discord.com/api/v9/quests/@me?x=1")
	if err != nil {
		t.Fatal(err)
	}
	body, _ := io.ReadAll(resp.Body)
	resp.Body.Close()
	if resp.StatusCode != 200 || string(body) != emptyQuests {
		t.Fatalf("quest answer: %d %q", resp.StatusCode, body)
	}
	if resp.ProtoMajor != 2 {
		t.Errorf("intercepted client connection is HTTP/%d, want 2", resp.ProtoMajor)
	}
	if n := upstreamHits.Load(); n != 0 {
		t.Fatalf("quest request reached upstream %d times", n)
	}

	req, _ := http.NewRequest("POST", "https://discord.com/api/v9/channels/1/messages?a=b", strings.NewReader("hello"))
	req.Header.Set("Authorization", "token")
	resp, err = h.client.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	body, _ = io.ReadAll(resp.Body)
	resp.Body.Close()
	if resp.StatusCode != http.StatusTeapot || string(body) != "discord.com/api/v9/channels/1/messages?a=b hello" {
		t.Fatalf("relayed answer: %d %q", resp.StatusCode, body)
	}
	if got := resp.Header.Get("X-Seen-Auth"); got != "token" {
		t.Errorf("Authorization upstream = %q", got)
	}
	if got := resp.Header.Get("X-Seen-Forwarded"); got != "" {
		t.Errorf("X-Forwarded-For was added: %q", got)
	}
}

func TestOtherHostsAreBlindTunnels(t *testing.T) {
	echo, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer echo.Close()
	go func() {
		for {
			c, err := echo.Accept()
			if err != nil {
				return
			}
			go func() { _, _ = io.Copy(c, c); c.Close() }()
		}
	}()
	h := newHarness(t, echo.Addr().String())

	conn, err := net.Dial("tcp", h.addr)
	if err != nil {
		t.Fatal(err)
	}
	defer conn.Close()
	// The payload rides in the same write as the CONNECT request: it must not be lost.
	payload := "\x00not tls, not http\xff"
	if _, err := io.WriteString(conn, "CONNECT gateway.discord.gg:443 HTTP/1.1\r\nHost: gateway.discord.gg:443\r\n\r\n"+payload); err != nil {
		t.Fatal(err)
	}
	r := bufio.NewReader(conn)
	resp, err := http.ReadResponse(r, nil)
	if err != nil || resp.StatusCode != 200 {
		t.Fatalf("CONNECT: %v %v", resp, err)
	}
	got := make([]byte, len(payload))
	if _, err := io.ReadFull(r, got); err != nil || string(got) != payload {
		t.Fatalf("tunnel echoed %q, %v", got, err)
	}
}

func TestCAIsPrivateAndOnlySignsDiscord(t *testing.T) {
	ca, dir := testCA(t)
	for _, name := range []string{"ca.key", "ca.pem"} {
		info, err := os.Stat(filepath.Join(dir, name))
		if err != nil {
			t.Fatal(err)
		}
		if mode := info.Mode().Perm(); mode != 0o600 {
			t.Errorf("%s mode = %o, want 600", name, mode)
		}
	}
	again, err := loadOrCreateCA(filepath.Join(dir, "ca.pem"), filepath.Join(dir, "ca.key"))
	if err != nil || !again.cert.Equal(ca.cert) {
		t.Fatalf("second start made a new CA (err %v)", err)
	}

	roots := x509.NewCertPool()
	roots.AddCert(ca.cert)
	leaves := newLeafCache(ca)
	for host, wantOK := range map[string]bool{"discord.com": true, "ptb.discord.com": true, "example.org": false} {
		leaf, err := leaves.get(host)
		if err != nil {
			t.Fatal(err)
		}
		_, err = leaf.Leaf.Verify(x509.VerifyOptions{Roots: roots, DNSName: host})
		if (err == nil) != wantOK {
			t.Errorf("verify %s: err = %v, want ok = %v", host, err, wantOK)
		}
	}
}

func TestBundleIsSystemRootsPlusCA(t *testing.T) {
	ca, dir := testCA(t)
	other, _ := testCA(t)
	roots := filepath.Join(dir, "roots.pem")
	if err := os.WriteFile(roots, other.certPEM, 0o644); err != nil {
		t.Fatal(err)
	}
	bundle := filepath.Join(dir, "bundle.pem")
	if err := writeBundle(bundle, roots, ca.certPEM); err != nil {
		t.Fatal(err)
	}
	data, err := os.ReadFile(bundle)
	if err != nil {
		t.Fatal(err)
	}
	if want := string(other.certPEM) + string(ca.certPEM); string(data) != want {
		t.Errorf("bundle is not roots followed by the CA:\n%s", data)
	}
	if err := writeBundle(bundle, filepath.Join(dir, "missing.pem"), ca.certPEM); err == nil {
		t.Error("missing system roots were accepted")
	}
}
