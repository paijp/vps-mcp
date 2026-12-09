package main

import (
	"bufio"
	"context"
	"crypto/ed25519"
	"crypto/rand"
	"crypto/tls"
	"crypto/x509"
	"encoding/base64"
	"encoding/binary"
	"encoding/json"
	"encoding/pem"
	"errors"
	"flag"
	"fmt"
	"io"
	"log"
	"math/big"
	"net"
	"os"
	"strings"
	"sync"
	"syscall"
	"time"
)

// ---- keys ----

func cmdKeygen(args []string) error {
	if len(args) != 1 {
		usage()
	}
	if _, err := os.Stat(args[0]); err == nil {
		return fmt.Errorf("%s exists", args[0])
	}
	_, priv, err := ed25519.GenerateKey(rand.Reader)
	if err != nil {
		return err
	}
	der, _ := x509.MarshalPKCS8PrivateKey(priv)
	data := pem.EncodeToMemory(&pem.Block{Type: "PRIVATE KEY", Bytes: der})
	if err := os.WriteFile(args[0], data, 0600); err != nil {
		return err
	}
	fmt.Println(pubString(priv.Public().(ed25519.PublicKey)))
	return nil
}

func cmdPubkey(args []string) error {
	if len(args) != 1 {
		usage()
	}
	k, err := loadKey(args[0])
	if err != nil {
		return err
	}
	fmt.Println(pubString(k.Public().(ed25519.PublicKey)))
	return nil
}

func loadKey(path string) (ed25519.PrivateKey, error) {
	data, err := os.ReadFile(path)
	if err != nil {
		return nil, err
	}
	b, _ := pem.Decode(data)
	if b == nil {
		return nil, errors.New("no PEM block in " + path)
	}
	k, err := x509.ParsePKCS8PrivateKey(b.Bytes)
	if err != nil {
		return nil, err
	}
	ek, ok := k.(ed25519.PrivateKey)
	if !ok {
		return nil, errors.New("not an Ed25519 key: " + path)
	}
	return ek, nil
}

// pubString is the text form of a public key: 43 characters, base64url.
func pubString(p ed25519.PublicKey) string {
	return base64.RawURLEncoding.EncodeToString(p)
}

// ---- peers ----

// peers maps an IP address to the public key allowed for it. The file has
// one "IP PUBKEY" per line; # starts a comment. It is reread when it changes.
type peers struct {
	path  string
	mu    sync.RWMutex
	mtime time.Time
	byIP  map[string]string
}

func (p *peers) reload() {
	st, err := os.Stat(p.path)
	if err != nil {
		log.Printf("relay: peers: %v", err)
		return
	}
	p.mu.RLock()
	same := st.ModTime().Equal(p.mtime)
	p.mu.RUnlock()
	if same {
		return
	}
	data, err := os.ReadFile(p.path)
	if err != nil {
		log.Printf("relay: peers: %v", err)
		return
	}
	m := map[string]string{}
	for n, line := range strings.Split(string(data), "\n") {
		if i := strings.IndexByte(line, '#'); i >= 0 {
			line = line[:i]
		}
		f := strings.Fields(line)
		if len(f) == 0 {
			continue
		}
		ip := net.ParseIP(f[0])
		if len(f) != 2 || ip == nil || len(f[1]) != 43 {
			log.Printf("relay: peers line %d ignored", n+1)
			continue
		}
		m[ip.String()] = f[1]
	}
	p.mu.Lock()
	p.byIP, p.mtime = m, st.ModTime()
	p.mu.Unlock()
	log.Printf("relay: peers: %d entries", len(m))
}

func (p *peers) key(ip string) string {
	p.mu.RLock()
	defer p.mu.RUnlock()
	return p.byIP[ip]
}

// ---- relay ----

type relay struct {
	key      ed25519.PrivateKey
	cert     tls.Certificate
	peers    *peers
	helper   string
	self     string // this host's address, as the pods advertise it
	peerPort int

	mu   sync.Mutex
	lns  map[string]net.Listener // cluster -> listener inside its pod
	gens map[string]uint64
}

func runRelay(args []string) error {
	fs := flag.NewFlagSet("relay", flag.ExitOnError)
	keyPath := fs.String("key", "/etc/rqrelay/node.key", "Ed25519 private key")
	peersPath := fs.String("peers", "/etc/rqrelay/peers", "IP and public key of each peer host")
	helperSock := fs.String("helper", "/run/rqrelay/helper.sock", "helper socket")
	listen := fs.String("listen", ":14443", "TLS listen address for peers")
	peerPort := fs.Int("peer-port", 14443, "TLS port of the peers")
	self := fs.String("self", "", "this host's public IP (what the pods advertise)")
	fs.Parse(args)
	if net.ParseIP(*self) == nil {
		return errors.New("-self must be this host's IP")
	}
	k, err := loadKey(*keyPath)
	if err != nil {
		return err
	}
	cert, err := selfCert(k)
	if err != nil {
		return err
	}
	r := &relay{key: k, cert: cert, peers: &peers{path: *peersPath}, helper: *helperSock,
		self: net.ParseIP(*self).String(), peerPort: *peerPort,
		lns: map[string]net.Listener{}, gens: map[string]uint64{}}
	r.peers.reload()
	go func() {
		for range time.Tick(5 * time.Second) {
			r.peers.reload()
		}
	}()
	go r.watch()

	l, err := net.Listen("tcp", *listen)
	if err != nil {
		return err
	}
	log.Printf("relay: %s listening on %s", pubString(k.Public().(ed25519.PublicKey)), *listen)
	for {
		c, err := l.Accept()
		if err != nil {
			return err
		}
		go r.inbound(c)
	}
}

// selfCert makes a throwaway certificate for the key. Nobody checks its
// fields: peers compare the public key only.
func selfCert(k ed25519.PrivateKey) (tls.Certificate, error) {
	tmpl := &x509.Certificate{
		SerialNumber: big.NewInt(1),
		NotBefore:    time.Now().Add(-time.Hour),
		NotAfter:     time.Now().Add(100 * 365 * 24 * time.Hour),
		KeyUsage:     x509.KeyUsageDigitalSignature,
		ExtKeyUsage:  []x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth, x509.ExtKeyUsageClientAuth},
	}
	der, err := x509.CreateCertificate(rand.Reader, tmpl, tmpl, k.Public(), k)
	if err != nil {
		return tls.Certificate{}, err
	}
	return tls.Certificate{Certificate: [][]byte{der}, PrivateKey: k}, nil
}

// pinned returns a VerifyPeerCertificate that accepts only want.
func pinned(want string) func([][]byte, [][]*x509.Certificate) error {
	return func(raw [][]byte, _ [][]*x509.Certificate) error {
		if want == "" || len(raw) == 0 {
			return errors.New("peer not allowed")
		}
		c, err := x509.ParseCertificate(raw[0])
		if err != nil {
			return err
		}
		pk, ok := c.PublicKey.(ed25519.PublicKey)
		if !ok || pubString(pk) != want {
			return errors.New("peer key mismatch")
		}
		return nil
	}
}

// watch keeps a WATCH connection to the helper and serves every listener it
// hands over. On a broken connection it reconnects.
func (r *relay) watch() {
	for {
		err := r.watchOnce()
		log.Printf("relay: helper: %v; retrying", err)
		time.Sleep(2 * time.Second)
	}
}

func (r *relay) watchOnce() error {
	c, err := net.DialUnix("unixpacket", nil, &net.UnixAddr{Name: r.helper, Net: "unixpacket"})
	if err != nil {
		return err
	}
	defer c.Close()
	if _, err := c.Write([]byte("WATCH\n")); err != nil {
		return err
	}
	for {
		msg, f, err := recvFD(c)
		if err != nil {
			return err
		}
		var m struct {
			Op      string
			Cluster string
			Netns   uint64
		}
		if json.Unmarshal(msg, &m) != nil || !clusterName.MatchString(m.Cluster) {
			if f != nil {
				f.Close()
			}
			continue
		}
		switch m.Op {
		case "listen":
			if f == nil {
				continue
			}
			ln, err := net.FileListener(f)
			f.Close()
			if err != nil {
				log.Printf("relay: %s: %v", m.Cluster, err)
				continue
			}
			r.mu.Lock()
			if old := r.lns[m.Cluster]; old != nil {
				old.Close()
			}
			r.lns[m.Cluster] = ln
			r.gens[m.Cluster] = m.Netns
			r.mu.Unlock()
			log.Printf("relay: %s: listener for netns %d", m.Cluster, m.Netns)
			go r.serveCluster(m.Cluster, ln)
		case "gone":
			r.mu.Lock()
			if old := r.lns[m.Cluster]; old != nil {
				old.Close()
				delete(r.lns, m.Cluster)
			}
			r.mu.Unlock()
			log.Printf("relay: %s: gone", m.Cluster)
		}
	}
}

func recvFD(c *net.UnixConn) ([]byte, *os.File, error) {
	buf := make([]byte, 4096)
	oob := make([]byte, syscall.CmsgSpace(4))
	n, oobn, _, _, err := c.ReadMsgUnix(buf, oob)
	if err != nil {
		return nil, nil, err
	}
	if n == 0 {
		return nil, nil, io.EOF
	}
	var f *os.File
	if msgs, err := syscall.ParseSocketControlMessage(oob[:oobn]); err == nil {
		for _, m := range msgs {
			if fds, err := syscall.ParseUnixRights(&m); err == nil {
				for i, fd := range fds {
					if i == 0 {
						f = os.NewFile(uintptr(fd), "fd")
					} else {
						syscall.Close(fd)
					}
				}
			}
		}
	}
	return buf[:n], f, nil
}

// serveCluster accepts the connections rqlite in the pod makes to its peers.
func (r *relay) serveCluster(cluster string, ln net.Listener) {
	for {
		c, err := ln.Accept()
		if err != nil {
			return // closed: replaced or gone
		}
		go r.outbound(cluster, c.(*net.TCPConn))
	}
}

func origDst(c *net.TCPConn) (string, int, error) {
	raw, err := c.SyscallConn()
	if err != nil {
		return "", 0, err
	}
	var ip string
	var port int
	var gerr error
	raw.Control(func(fd uintptr) {
		// SO_ORIGINAL_DST returns a sockaddr_in; IPv6Mreq is a 20-byte
		// buffer, large enough to receive it.
		m, err := syscall.GetsockoptIPv6Mreq(int(fd), syscall.SOL_IP, 80)
		if err != nil {
			gerr = err
			return
		}
		b := m.Multiaddr
		port = int(binary.BigEndian.Uint16(b[2:4]))
		ip = net.IPv4(b[4], b[5], b[6], b[7]).String()
	})
	return ip, port, gerr
}

func (r *relay) outbound(cluster string, c *net.TCPConn) {
	defer c.Close()
	ip, port, err := origDst(c)
	if err != nil {
		log.Printf("relay: %s: original destination: %v", cluster, err)
		return
	}
	if port != raftPort {
		log.Printf("relay: %s: unexpected port %s:%d", cluster, ip, port)
		return
	}
	var up net.Conn
	if ip == r.self {
		up, err = r.dialLocal(cluster)
	} else {
		up, err = r.dialPeer(cluster, ip)
	}
	if err != nil {
		log.Printf("relay: %s: -> %s: %v", cluster, ip, err)
		return
	}
	defer up.Close()
	pipe(c, up)
}

func (r *relay) dialPeer(cluster, ip string) (net.Conn, error) {
	want := r.peers.key(ip)
	if want == "" {
		return nil, errors.New("not in peers")
	}
	cfg := &tls.Config{
		MinVersion:            tls.VersionTLS13,
		Certificates:          []tls.Certificate{r.cert},
		InsecureSkipVerify:    true, // replaced by the pinned key check
		VerifyPeerCertificate: pinned(want),
		ServerName:            "rqrelay",
	}
	d := &tls.Dialer{NetDialer: &net.Dialer{Timeout: 5 * time.Second, KeepAlive: 15 * time.Second}, Config: cfg}
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	c, err := d.DialContext(ctx, "tcp", net.JoinHostPort(ip, fmt.Sprint(r.peerPort)))
	if err != nil {
		return nil, err
	}
	if _, err := fmt.Fprintf(c, "RQ1 %s\n", cluster); err != nil {
		c.Close()
		return nil, err
	}
	return c, nil
}

// dialLocal asks the helper for a connection to rqlite in the local pod.
func (r *relay) dialLocal(cluster string) (net.Conn, error) {
	c, err := net.DialUnix("unixpacket", nil, &net.UnixAddr{Name: r.helper, Net: "unixpacket"})
	if err != nil {
		return nil, err
	}
	defer c.Close()
	if _, err := fmt.Fprintf(c, "DIAL %s\n", cluster); err != nil {
		return nil, err
	}
	msg, f, err := recvFD(c)
	if err != nil {
		return nil, err
	}
	if f == nil {
		return nil, fmt.Errorf("helper: %s", strings.TrimSpace(string(msg)))
	}
	defer f.Close()
	return net.FileConn(f)
}

func (r *relay) inbound(raw net.Conn) {
	defer raw.Close()
	host, _, _ := net.SplitHostPort(raw.RemoteAddr().String())
	host = net.ParseIP(host).String()
	cfg := &tls.Config{
		MinVersion:            tls.VersionTLS13,
		Certificates:          []tls.Certificate{r.cert},
		ClientAuth:            tls.RequireAnyClientCert,
		VerifyPeerCertificate: pinned(r.peers.key(host)), // key must match the source IP
	}
	c := tls.Server(raw, cfg)
	c.SetDeadline(time.Now().Add(10 * time.Second))
	if err := c.Handshake(); err != nil {
		log.Printf("relay: from %s: %v", host, err)
		return
	}
	br := bufio.NewReader(c)
	line, err := br.ReadString('\n')
	if err != nil {
		return
	}
	f := strings.Fields(line)
	if len(f) != 2 || f[0] != "RQ1" || !clusterName.MatchString(f[1]) {
		log.Printf("relay: from %s: bad header", host)
		return
	}
	c.SetDeadline(time.Time{})
	if tc, ok := raw.(*net.TCPConn); ok {
		tc.SetKeepAlive(true)
		tc.SetKeepAlivePeriod(15 * time.Second)
	}
	up, err := r.dialLocal(f[1])
	if err != nil {
		log.Printf("relay: from %s: %s: %v", host, f[1], err)
		return
	}
	defer up.Close()
	pipe(&bufConn{c, br}, up)
}

type bufConn struct {
	net.Conn
	r *bufio.Reader
}

func (b *bufConn) Read(p []byte) (int, error) { return b.r.Read(p) }

// pipe copies both ways until both directions finish, passing half-closes on.
func pipe(a, b net.Conn) {
	var wg sync.WaitGroup
	cp := func(dst, src net.Conn) {
		defer wg.Done()
		io.Copy(dst, src)
		closeWrite(dst)
	}
	wg.Add(2)
	go cp(a, b)
	go cp(b, a)
	wg.Wait()
}

func closeWrite(c net.Conn) {
	switch x := c.(type) {
	case *net.TCPConn:
		x.CloseWrite()
	case *tls.Conn:
		x.CloseWrite()
	case *bufConn:
		closeWrite(x.Conn)
	default:
		c.Close()
	}
}
