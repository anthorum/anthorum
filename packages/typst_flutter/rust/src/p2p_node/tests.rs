//! In-process nodes on loopback; a TCP echo server stands in for the DAV
//! server.

use super::*;
use tokio::io::AsyncReadExt;

/// A 127.0.0.1 echo server; returns its port.
async fn echo_server() -> u16 {
    let listener = TcpListener::bind(("127.0.0.1", 0)).await.unwrap();
    let port = listener.local_addr().unwrap().port();
    tokio::spawn(async move {
        while let Ok((tcp, _)) = listener.accept().await {
            tokio::spawn(async move {
                let (mut r, mut w) = tcp.into_split();
                let _ = tokio::io::copy(&mut r, &mut w).await;
                let _ = w.shutdown().await;
            });
        }
    });
    port
}

struct Peer {
    node: Arc<Node>,
    paired: Arc<Mutex<Vec<PairedPeer>>>,
}

async fn peer(name: &str) -> Peer {
    peer_that_waits(name, CONNECT_TIMEOUT).await
}

async fn peer_that_waits(name: &str, connect_timeout: Duration) -> Peer {
    let port = echo_server().await;
    let key = SecretKey::generate();
    let config = Config {
        production: false,
        connect_timeout,
        hangup_grace: Duration::from_secs(1),
    };
    let node = Node::bind(key, config, port, name.into()).await.unwrap();
    let paired: Arc<Mutex<Vec<PairedPeer>>> = Default::default();
    let events = paired.clone();
    node.set_pairs(Arc::new(move |p| {
        events.lock().unwrap().push(p);
        true
    }));
    Peer {
        node: Arc::new(node),
        paired,
    }
}

/// `addr` with only its IPv4 port on 127.0.0.1. The nodes advertise the
/// machine's LAN and IPv6 addresses too, and on some networks a Mac drops QUIC
/// packets it sends to its own LAN or IPv6 address, so dialling those from the
/// same process hangs until the test times out.
fn loopback(addr: EndpointAddr) -> EndpointAddr {
    let port = addr
        .ip_addrs()
        .find(|a| a.is_ipv4())
        .expect("no IPv4 address")
        .port();
    EndpointAddr::new(addr.id).with_ip_addr(std::net::SocketAddr::from(([127, 0, 0, 1], port)))
}

/// `code` with its address narrowed to loopback (see [`loopback`]).
fn loopback_code(code: &str) -> String {
    let (addr, secret) = decode_code(code).unwrap();
    encode_code(&loopback(addr), &secret)
}

/// Lets `a` dial `b` without discovery, and returns `b`'s id.
async fn introduce(a: &Peer, b: &Peer) -> String {
    let addr = b.node.addr().await;
    assert!(addr.ip_addrs().next().is_some(), "no direct address");
    let addr = loopback(addr);
    a.node.shared.addrs.lock().unwrap().insert(addr.id, addr);
    b.node.id()
}

/// Sends `data` through `port` and returns what came back before EOF.
async fn round_trip(port: u16, data: &[u8]) -> Vec<u8> {
    round_trip_result(port, data).await.0
}

/// [`round_trip`], plus the read error that ended it early, if any.
async fn round_trip_result(port: u16, data: &[u8]) -> (Vec<u8>, Option<std::io::Error>) {
    let tcp = TcpStream::connect(("127.0.0.1", port)).await.unwrap();
    let (mut r, mut w) = tcp.into_split();
    let data = data.to_vec();
    let writer = tokio::spawn(async move {
        let _ = w.write_all(&data).await;
        let _ = w.shutdown().await;
    });
    let mut back = Vec::new();
    let error = r.read_to_end(&mut back).await.err();
    let _ = writer.await;
    (back, error)
}

fn run<F: std::future::Future<Output = ()>>(f: F) {
    runtime().block_on(async {
        tokio::time::timeout(Duration::from_secs(60), f)
            .await
            .expect("test timed out")
    });
}

#[test]
fn bytes_round_trip_through_the_tunnel() {
    run(async {
        let (a, b) = (peer("Ay").await, peer("Bee").await);
        let id = introduce(&a, &b).await;
        b.node.set_paired_peers(vec![a.node.id()]).unwrap();
        let port = a.node.open_peer_port(&id).await.unwrap();
        assert_eq!(a.node.open_peer_port(&id).await.unwrap(), port);

        let big: Vec<u8> = (0..3_000_000u32).map(|i| (i * 31 % 251) as u8).collect();
        // 3 MB backs up in the receive buffer of a debug build. noq-proto
        // before 1.5 never merged the chunks it had compacted, so this closed
        // the connection with "too many gaps in stream buffer" (P2P.F1).
        let (one, two) = tokio::join!(round_trip_result(port, &big), round_trip(port, b"hello"));
        let (one, error) = one;
        assert!(
            one == big,
            "large echo differs ({} bytes back, {error:?})",
            one.len()
        );
        assert_eq!(two, b"hello");
        // Loopback, or this machine's own address once iroh moved the
        // connection there: both are on this network and work offline.
        assert_eq!(a.node.peer_route(&id).await, "lan");

        a.node.close_peer_port(&id);
        tokio::time::sleep(Duration::from_millis(50)).await;
        assert!(TcpStream::connect(("127.0.0.1", port)).await.is_err());
    });
}

#[test]
fn unpaired_node_is_refused() {
    run(async {
        let (a, b) = (peer("Ay").await, peer("Bee").await);
        let id = introduce(&a, &b).await;
        let port = a.node.open_peer_port(&id).await.unwrap();
        assert!(round_trip(port, b"secret").await.is_empty());
        assert_eq!(a.node.peer_route(&id).await, "offline");

        b.node.set_paired_peers(vec![a.node.id()]).unwrap();
        assert_eq!(round_trip(port, b"now").await, b"now");

        // Unpairing cuts off the live connection at its next stream.
        b.node.set_paired_peers(vec![]).unwrap();
        assert!(round_trip(port, b"again").await.is_empty());
    });
}

#[test]
fn unpairing_ends_an_open_stream() {
    run(async {
        let (a, b) = (peer("Ay").await, peer("Bee").await);
        let id = introduce(&a, &b).await;
        b.node.set_paired_peers(vec![a.node.id()]).unwrap();
        let port = a.node.open_peer_port(&id).await.unwrap();
        let mut tcp = TcpStream::connect(("127.0.0.1", port)).await.unwrap();
        tcp.write_all(b"ping").await.unwrap();
        let mut back = [0u8; 4];
        tcp.read_exact(&mut back).await.unwrap();

        // The stream stays open, as an HTTP keep-alive does.
        b.node.set_paired_peers(vec![]).unwrap();
        let ended = tokio::time::timeout(Duration::from_secs(5), async {
            loop {
                let _ = tcp.write_all(b"more").await;
                match tcp.read(&mut back).await {
                    Ok(0) | Err(_) => break,
                    Ok(_) => tokio::time::sleep(Duration::from_millis(20)).await,
                }
            }
        });
        ended.await.expect("the open stream outlived the pairing");
        assert!(b.node.shared.incoming.lock().unwrap().is_empty());
    });
}

#[test]
fn two_callers_share_one_port() {
    run(async {
        let (a, b) = (peer("Ay").await, peer("Bee").await);
        let id = introduce(&a, &b).await;
        b.node.set_paired_peers(vec![a.node.id()]).unwrap();
        let (one, two) = tokio::join!(a.node.open_peer_port(&id), a.node.open_peer_port(&id));
        assert_eq!(one.unwrap(), two.unwrap());
    });
}

#[test]
fn silent_pairing_callers_are_limited() {
    run(async {
        let (a, b) = (peer("Ay").await, peer("Bee").await);
        let addr = loopback(b.node.addr().await);
        let mut silent = Vec::new();
        for _ in 0..PAIR_CALLERS {
            let conn = a.node.endpoint.connect(addr.clone(), PAIR_ALPN).await;
            silent.push(conn.unwrap());
        }
        while b.node.shared.pair_callers.available_permits() > 0 {
            tokio::time::sleep(Duration::from_millis(10)).await;
        }
        let extra = a.node.endpoint.connect(addr, PAIR_ALPN).await.unwrap();
        extra.closed().await;
        // A place is free again once a caller leaves.
        silent.pop().unwrap().close(0u32.into(), b"");
        while b.node.shared.pair_callers.available_permits() == 0 {
            tokio::time::sleep(Duration::from_millis(10)).await;
        }
    });
}

#[test]
fn pairing_needs_the_right_fresh_unused_secret() {
    run(async {
        let (a, b, c) = (peer("Ay").await, peer("Bee").await, peer("Sea").await);
        let shown = b.node.pairing_code().await.unwrap();
        let code = loopback_code(&shown);
        // A second code, made while the first is still open, changes nothing.
        b.node.pairing_code().await.unwrap();

        let (addr, mut secret) = decode_code(&code).unwrap();
        secret[0] ^= 1;
        let err = c.node.pair(&encode_code(&addr, &secret)).await.unwrap_err();
        assert_eq!(err.kind, PeerErrorKind::PairingRefused, "{err}");
        assert!(err.message.contains("Wrong"), "{err}");

        let peer = a.node.pair(&code).await.unwrap();
        assert_eq!(
            peer,
            PairedPeer {
                node_id: b.node.id(),
                name: "Bee".into(),
                code: code.clone()
            }
        );
        let events = b.paired.lock().unwrap().clone();
        assert_eq!(
            events,
            vec![PairedPeer {
                node_id: a.node.id(),
                name: "Ay".into(),
                code: shown
            }]
        );
        // Both sides now let the other through, and B can dial A back.
        let port = a.node.open_peer_port(&b.node.id()).await.unwrap();
        assert_eq!(round_trip(port, b"a to b").await, b"a to b");
        let port = b.node.open_peer_port(&a.node.id()).await.unwrap();
        assert_eq!(round_trip(port, b"b to a").await, b"b to a");

        let err = c.node.pair(&code).await.unwrap_err();
        assert_eq!(err.kind, PeerErrorKind::PairingRefused, "{err}");
        assert!(err.message.contains("already used"), "{err}");

        let code = loopback_code(&b.node.pairing_code().await.unwrap());
        for p in b.node.shared.pending.lock().unwrap().iter_mut() {
            p.expires = Instant::now() - Duration::from_secs(1);
        }
        let err = c.node.pair(&code).await.unwrap_err();
        assert_eq!(err.kind, PeerErrorKind::PairingRefused, "{err}");
        assert!(err.message.contains("expired"), "{err}");

        assert!(!b.node.shared.is_paired(&c.node.endpoint.id()));
        assert_eq!(b.paired.lock().unwrap().len(), 1);
        let err = c.node.pair("TYLOG1NOTACODE").await.unwrap_err();
        assert_eq!(err.kind, PeerErrorKind::PairingRefused, "{err}");
    });
}

#[test]
fn pairing_code_round_trips() {
    let addr = EndpointAddr::new(SecretKey::generate().public())
        .with_ip_addr("192.168.1.7:4321".parse().unwrap())
        .with_ip_addr("[fe80::1]:9".parse().unwrap())
        .with_relay_url("https://euw1-1.relay.n0.iroh.link./".parse().unwrap());
    let code = encode_code(&addr, &[7; 16]);
    assert!(code.starts_with("TYLOG1"));
    assert!(code[6..].bytes().all(|c| B32.contains(&c)), "{code}");
    let (back, secret) = decode_code(&code.to_lowercase()).unwrap();
    assert_eq!((back, secret), (addr, [7; 16]));
    assert!(decode_code("TYLOG1AAAA").is_err());
    assert!(decode_code("hello").is_err());
}

#[test]
fn lan_addresses_count_as_this_network() {
    let on = |remote: &str, own: Option<&str>| {
        same_network(
            &TransportAddr::Ip(remote.parse().unwrap()),
            &LocalTransportAddr::Ip(own.map(|ip| ip.parse().unwrap())),
        )
    };
    assert!(on("192.168.1.42:7000", None));
    assert!(on("10.0.0.5:1", None));
    assert!(on("169.254.3.4:1", None));
    assert!(on("[fe80::1]:1", None));
    assert!(on("[fd12::1]:1", None));
    assert!(!on("85.240.1.2:7000", None));
    assert!(!on("[2001:db8::1]:1", None));
    // Public addresses inside one home: the same /64, or this very machine.
    assert!(on("[2001:db8:0:7::1]:1", Some("2001:db8:0:7::2")));
    assert!(!on("[2001:db8:0:8::1]:1", Some("2001:db8:0:7::2")));
    assert!(on("85.240.1.2:7000", Some("85.240.1.2")));
    assert!(!on("85.240.1.2:7000", Some("85.240.1.3")));
    assert!(!on("85.240.1.2:7000", Some("192.168.1.42")));
}

/// A paired phone that is out of the house: each sync round calls it again
/// before the dial of an earlier round has given up.
#[test]
fn calls_to_a_device_that_is_away_do_not_pile_up() {
    run(async {
        let patience = Duration::from_secs(2);
        let a = peer_that_waits("Ay", patience).await;
        // Takes the packets and never answers.
        let silent = tokio::net::UdpSocket::bind(("127.0.0.1", 0)).await.unwrap();
        let away = SecretKey::generate().public();
        let addr = EndpointAddr::new(away).with_ip_addr(silent.local_addr().unwrap());
        a.node.shared.addrs.lock().unwrap().insert(away, addr);
        let port = a.node.open_peer_port(&away.to_string()).await.unwrap();

        let started = Instant::now();
        let calls: Vec<_> = (0..8)
            .map(|_| tokio::spawn(round_trip(port, b"OPTIONS")))
            .collect();
        for call in calls {
            assert!(call.await.unwrap().is_empty());
        }
        // One after another they took eight times the patience.
        let took = started.elapsed();
        assert!(took < patience * 3, "the last socket closed after {took:?}");

        // The failure is not kept: the next call dials again.
        let again = Instant::now();
        assert!(round_trip(port, b"OPTIONS").await.is_empty());
        assert!(again.elapsed() >= patience / 2, "did not dial again");
    });
}

/// The peer is connected, but its app never answers the call.
#[test]
fn a_caller_that_hung_up_frees_its_socket() {
    run(async {
        let (a, b) = (peer("Ay").await, peer("Bee").await);
        let id = introduce(&a, &b).await;
        b.node.set_paired_peers(vec![a.node.id()]).unwrap();
        // Accepted by the system, never read or answered by a program.
        let mute = TcpListener::bind(("127.0.0.1", 0)).await.unwrap();
        b.node
            .configure(mute.local_addr().unwrap().port(), "Bee".into());
        let port = a.node.open_peer_port(&id).await.unwrap();
        let mut tcp = TcpStream::connect(("127.0.0.1", port)).await.unwrap();
        tcp.write_all(b"OPTIONS").await.unwrap();
        // Hangs up, and keeps this end to see the tunnel's end close.
        tcp.shutdown().await.unwrap();
        let mut rest = Vec::new();
        let closed = tokio::time::timeout(Duration::from_secs(10), tcp.read_to_end(&mut rest));
        let _ = closed.await.expect("the tunnel kept the socket");
    });
}

const OWN_NETWORK: &str = "ANTHORUM_TEST_OWN_NETWORK";

/// Runs this test again in a network of its own: one cable with an address
/// and no way to anywhere else, as the phones that joined a hotspot are for
/// the phone that shares it. False where that cannot be made.
fn in_own_network(test: &str) -> bool {
    if !cfg!(target_os = "linux") {
        return false;
    }
    let script = format!(
        "ip link set lo up && ip link add hot0 type veth peer name hot1 && \
         ip addr add 192.168.43.1/24 dev hot0 && ip link set hot0 up && \
         ip link set hot1 up && {OWN_NETWORK}=1 exec \"$0\" \"$@\""
    );
    let exe = std::env::current_exe().unwrap();
    let args = ["-n", "sh", "-c", &script];
    let rest = ["--exact", test, "--nocapture"];
    for sudo in [false, true] {
        let mut command = if sudo {
            let mut command = std::process::Command::new("sudo");
            command.args(["-n", "unshare"]);
            command
        } else {
            std::process::Command::new("unshare")
        };
        let ran = command.args(args).arg(&exe).args(rest).output();
        let Ok(ran) = ran else { continue };
        let said = String::from_utf8_lossy(&ran.stdout).to_string()
            + &String::from_utf8_lossy(&ran.stderr);
        if said.contains("test result:") {
            assert!(ran.status.success(), "{said}");
            return true;
        }
    }
    false
}

/// Two paired devices, both started anew, on a network that is not the way to
/// the internet (a hotspot for the phone that shares it): they find each
/// other there. The published mDNS crate spoke only on the main network.
#[test]
fn paired_devices_meet_off_the_main_network() {
    if std::env::var_os(OWN_NETWORK).is_none() {
        let name = "p2p_node::tests::paired_devices_meet_off_the_main_network";
        let ran = in_own_network(name);
        // Left out on a Mac or Windows, and on a developer's Linux without
        // `unshare` or the right to use it; CI on Linux must run it.
        let must = cfg!(target_os = "linux") && std::env::var_os("CI").is_some();
        assert!(ran || !must, "no network of its own");
        return;
    }
    let runtime = tokio::runtime::Builder::new_multi_thread()
        .worker_threads(2)
        .enable_all()
        .build()
        .unwrap();
    runtime.block_on(async {
        let config = Config {
            production: true,
            connect_timeout: CONNECT_TIMEOUT,
            hangup_grace: HANGUP_GRACE,
        };
        let mut nodes = Vec::new();
        for name in ["a", "b"] {
            let port = echo_server().await;
            let key = SecretKey::generate();
            let node = Node::bind(key, config, port, name.into()).await.unwrap();
            nodes.push(Arc::new(node));
        }
        let (a, b) = (&nodes[0], &nodes[1]);
        a.set_paired_peers(vec![b.id()]).unwrap();
        b.set_paired_peers(vec![a.id()]).unwrap();
        // Nobody told `a` where `b` is: only discovery can.
        let port = a.open_peer_port(&b.id()).await.unwrap();
        let started = Instant::now();
        loop {
            let (back, _) = round_trip_result(port, b"hello").await;
            if back == b"hello" {
                break;
            }
            assert!(started.elapsed() < Duration::from_secs(40), "not found");
            tokio::time::sleep(Duration::from_secs(1)).await;
        }
    });
}
