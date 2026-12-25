// discord-noquests is a loopback HTTP proxy for one Discord client.
//
// It decrypts only the hosts in interceptHosts (Discord's REST API), answers Quest endpoints with
// an empty result and relays every other request unchanged. All other CONNECT targets, the
// gateway websocket among them, are blind TCP tunnels: their bytes are never read.
package main

import (
	"context"
	"crypto/tls"
	"errors"
	"flag"
	"io"
	"log"
	"net"
	"net/http"
	"net/http/httputil"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"time"
)

// interceptHosts are the only hosts whose TLS is terminated here.
var interceptHosts = map[string]bool{
	"discord.com":        true,
	"ptb.discord.com":    true,
	"canary.discord.com": true,
	"discordapp.com":     true,
}

// caDomains are the name constraints of the CA: it cannot sign for anything else.
var caDomains = []string{"discord.com", "discordapp.com"}

var questPath = regexp.MustCompile(`^/api(/v\d+)?/quests(/|$)`)

// emptyQuests has no quests under every list key the Quest endpoints are known to use.
const emptyQuests = `{"quests":[],"excluded_quests":[],"quest_enrollment_blocked_until":null}`

func isQuestPath(path string) bool { return questPath.MatchString(path) }

type dialFunc func(ctx context.Context, network, addr string) (net.Conn, error)

func main() {
	listen := flag.String("listen", "127.0.0.1:18474", "loopback address to listen on")
	stateDir := flag.String("state-dir", "", "directory for the CA and the trust bundle")
	systemRoots := flag.String("system-roots", "/etc/ssl/certs/ca-certificates.crt", "PEM file of the system trust roots")
	flag.Parse()
	log.SetFlags(0)

	if err := run(*listen, *stateDir, *systemRoots); err != nil {
		log.Fatal(err)
	}
}

func run(listen, stateDir, systemRoots string) error {
	if stateDir == "" {
		return errors.New("--state-dir is required")
	}
	host, _, err := net.SplitHostPort(listen)
	if err != nil {
		return err
	}
	if ip := net.ParseIP(host); ip == nil || !ip.IsLoopback() {
		return errors.New("--listen must be a loopback IP address, got " + host)
	}
	if err := os.MkdirAll(stateDir, 0o700); err != nil {
		return err
	}
	ca, err := loadOrCreateCA(filepath.Join(stateDir, "ca.pem"), filepath.Join(stateDir, "ca.key"))
	if err != nil {
		return err
	}
	if err := writeBundle(filepath.Join(stateDir, "bundle.pem"), systemRoots, ca.certPEM); err != nil {
		return err
	}

	ln, err := net.Listen("tcp", listen)
	if err != nil {
		return err
	}
	p := newProxy(ca, nil, (&net.Dialer{Timeout: 30 * time.Second}).DialContext)
	go func() { log.Fatal(p.serveIntercepted()) }()
	log.Printf("listening on %s", ln.Addr())
	return (&http.Server{Handler: p, ReadHeaderTimeout: 30 * time.Second}).Serve(ln)
}

type proxy struct {
	leaves *leafCache
	// conns hands hijacked CONNECT connections of intercepted hosts to the inner TLS server.
	conns chan net.Conn
	// upstream relays decrypted requests to the real host; plain relays http:// requests.
	upstream *httputil.ReverseProxy
	plain    *httputil.ReverseProxy
	dial     dialFunc
}

// newProxy takes the TLS config for upstream connections (nil: the system roots) and the dialer
// for every outgoing connection.
func newProxy(ca *authority, upstreamTLS *tls.Config, dial dialFunc) *proxy {
	transport := &http.Transport{
		// The proxy environment of this process must not loop requests back into itself.
		Proxy:               nil,
		DialContext:         dial,
		TLSClientConfig:     upstreamTLS,
		ForceAttemptHTTP2:   true,
		TLSHandshakeTimeout: 30 * time.Second,
		IdleConnTimeout:     90 * time.Second,
		// The client's Accept-Encoding and the encoded body go through as they are.
		DisableCompression: true,
	}
	relay := func(scheme string) *httputil.ReverseProxy {
		return &httputil.ReverseProxy{
			Rewrite: func(r *httputil.ProxyRequest) {
				r.Out.URL.Scheme = scheme
				r.Out.URL.Host = r.In.Host
				r.Out.Host = r.In.Host
				// Go would add its own User-Agent when the client sent none.
				if _, ok := r.In.Header["User-Agent"]; !ok {
					r.Out.Header["User-Agent"] = nil
				}
			},
			Transport:     transport,
			FlushInterval: -1,
			ErrorLog:      log.New(io.Discard, "", 0),
		}
	}
	return &proxy{
		leaves:   newLeafCache(ca),
		conns:    make(chan net.Conn),
		upstream: relay("https"),
		plain:    relay("http"),
		dial:     dial,
	}
}

// ServeHTTP is the proxy port: CONNECT for https, absolute-URI requests for plain http.
func (p *proxy) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodConnect {
		if !r.URL.IsAbs() || r.URL.Scheme != "http" {
			http.Error(w, "this is a proxy", http.StatusBadRequest)
			return
		}
		p.plain.ServeHTTP(w, r)
		return
	}

	host, port, err := net.SplitHostPort(r.Host)
	if err != nil {
		http.Error(w, "bad CONNECT target", http.StatusBadRequest)
		return
	}
	intercept := port == "443" && interceptHosts[strings.ToLower(host)]

	var target net.Conn
	if !intercept {
		if target, err = p.dial(r.Context(), "tcp", r.Host); err != nil {
			http.Error(w, "upstream unreachable", http.StatusBadGateway)
			return
		}
	}
	closeBoth := func(client net.Conn) {
		if client != nil {
			client.Close()
		}
		if target != nil {
			target.Close()
		}
	}
	client, buffered, err := http.NewResponseController(w).Hijack()
	if err != nil {
		closeBoth(nil)
		return
	}
	if _, err := io.WriteString(client, "HTTP/1.1 200 Connection Established\r\n\r\n"); err != nil {
		closeBoth(client)
		return
	}
	// Bytes the client sent right behind the CONNECT request are already in the reader.
	early := io.LimitReader(buffered.Reader, int64(buffered.Reader.Buffered()))
	client = &prefixedConn{Conn: client, r: io.MultiReader(early, client)}

	if intercept {
		p.conns <- client
		return
	}
	tunnel(client, target)
}

// tunnel copies bytes both ways until both directions have ended.
func tunnel(a, b net.Conn) {
	done := make(chan struct{}, 2)
	pipe := func(dst, src net.Conn) {
		_, _ = io.Copy(dst, src)
		if c, ok := dst.(interface{ CloseWrite() error }); ok {
			_ = c.CloseWrite()
		} else {
			dst.Close()
		}
		done <- struct{}{}
	}
	go pipe(a, b)
	go pipe(b, a)
	<-done
	<-done
	a.Close()
	b.Close()
}

// prefixedConn is a connection whose first bytes were already read into a buffer.
type prefixedConn struct {
	net.Conn
	r io.Reader
}

func (c *prefixedConn) Read(b []byte) (int, error) { return c.r.Read(b) }

func (c *prefixedConn) CloseWrite() error {
	if cw, ok := c.Conn.(interface{ CloseWrite() error }); ok {
		return cw.CloseWrite()
	}
	return c.Conn.Close()
}

// serveIntercepted runs the HTTPS server (HTTP/1.1 and HTTP/2) the intercepted clients talk to.
func (p *proxy) serveIntercepted() error {
	srv := &http.Server{
		Handler:           http.HandlerFunc(p.serveDecrypted),
		ReadHeaderTimeout: 30 * time.Second,
		ErrorLog:          log.New(io.Discard, "", 0),
		TLSConfig: &tls.Config{
			MinVersion: tls.VersionTLS12,
			GetCertificate: func(hello *tls.ClientHelloInfo) (*tls.Certificate, error) {
				name := strings.ToLower(hello.ServerName)
				if !interceptHosts[name] {
					return nil, errors.New("not an intercepted host")
				}
				return p.leaves.get(name)
			},
		},
	}
	return srv.ServeTLS(chanListener(p.conns), "", "")
}

// serveDecrypted sees one decrypted request to an intercepted host.
func (p *proxy) serveDecrypted(w http.ResponseWriter, r *http.Request) {
	host := strings.ToLower(r.Host)
	if h, _, err := net.SplitHostPort(host); err == nil {
		host = h
	}
	if !interceptHosts[host] {
		http.Error(w, "misdirected request", http.StatusMisdirectedRequest)
		return
	}
	if isQuestPath(r.URL.Path) {
		// The path only: no query, headers or body, so no token reaches the log.
		log.Printf("blocked %s %s", r.Method, r.URL.Path)
		w.Header().Set("Content-Type", "application/json")
		w.WriteHeader(http.StatusOK)
		_, _ = io.WriteString(w, emptyQuests)
		return
	}
	p.upstream.ServeHTTP(w, r)
}

type chanListener chan net.Conn

func (l chanListener) Accept() (net.Conn, error) { return <-l, nil }
func (l chanListener) Close() error              { return nil }
func (l chanListener) Addr() net.Addr            { return &net.TCPAddr{IP: net.IPv4(127, 0, 0, 1)} }
