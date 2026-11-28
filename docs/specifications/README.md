# Specifications

External specifications and papers Ferry relies on, data-neutral; each content type's (naming conventions, file formats) are its app's. They're linked, not collected, since their licenses don't clearly permit redistribution.

## Sync

| Title | Source | Why it applies |
|---|---|---|
| Logical Physical Clocks and Consistent Snapshots in Globally Distributed Databases (Kulkarni et al.) | https://cse.buffalo.edu/tech-reports/2014-04.pdf | Hybrid logical clocks timestamp last-writer-wins fields close to wall time. |
| A Comprehensive Study of Convergent and Commutative Replicated Data Types (Shapiro et al.) | https://inria.hal.science/inria-00555588 | Defines the registers and sets the replicated data uses. |
| Delta State Replicated Data Types (Almeida, Shoker, Baquero) | https://arxiv.org/abs/1603.01529 | Shipping winning operations is a delta-state design. |
| Conflict-Free Replicated Relations, causal-length sets (Yu, Rostad) | https://dl.acm.org/doi/10.1145/3380787.3393678 | Delete and re-add of set elements, such as members and list entries, with one integer per element. |
| Making CRDTs Byzantine Fault Tolerant (Kleppmann) | https://martin.kleppmann.com/papers/bft-crdt-papoc22.pdf | Signed, hash-identified operations converge despite untrusted devices. |
| Byzantine Eventual Consistency and the Fundamental Limits of Device-to-Device Databases (Kleppmann, Howard) | https://arxiv.org/abs/2012.00472 | Sync protocol for signed operations. |
| Range-Based Set Reconciliation (Meyer) | https://arxiv.org/abs/2212.13567 | Repair sync when version vectors aren't enough. |
| Negentropy | https://github.com/hoytech/negentropy | Protocol and test vectors for range-based set reconciliation. |
| Partial Replication of CRDTs (Briot, Urso, Shapiro) | https://hal.science/hal-01287738 | Partial replicas for thin players. |
| The Art of the Fugue (Weidner, Kleppmann) | https://arxiv.org/abs/2305.00583 | Ordering collaborative lists without interleaving. |
| A Highly-Available Move Operation for Replicated Trees (Kleppmann et al.) | https://martin.kleppmann.com/papers/move-op.pdf | Moving items within a hierarchy without cycles. |
| cr-sqlite | https://github.com/vlcn-io/cr-sqlite | Clock-table storage of CRDT state in SQLite, borrowed as a design. |
| Corrosion | https://github.com/superfly/corrosion | Gap-free per-device sequences for catch-up. |
| Keyhive | https://www.inkandswitch.com/project/keyhive/ | Prior art on access control as a CRDT. |
| p2panda | https://p2panda.org | Prior art on signed per-author logs. |

## Sessions

| Title | Source | Why it applies |
|---|---|---|
| SIGMA: the "SIGn-and-MAc" Approach to Authenticated Diffie-Hellman (Krawczyk, 2003) | https://www.iacr.org/archive/crypto2003/27290399/27290399.pdf | A session's hello: fresh keys, signed with the identity whose key is named, over the whole exchange, the design TLS 1.3 follows. |
| RFC 7748, Elliptic Curves for Security | https://www.rfc-editor.org/rfc/rfc7748 | X25519, a session's fresh keys and their shared secret. |
| RFC 5869, HMAC-based Extract-and-Expand Key Derivation Function (HKDF) | https://www.rfc-editor.org/rfc/rfc5869 | A session's key each way, of the shared secret, salted by the exchange's hash. |
| RFC 8439, ChaCha20 and Poly1305 | https://www.rfc-editor.org/rfc/rfc8439 | Seals a session's messages, numbered. |

## Pairing

| Title | Source | Why it applies |
|---|---|---|
| CPace, a balanced composable PAKE (draft-irtf-cfrg-cpace) | https://datatracker.ietf.org/doc/draft-irtf-cfrg-cpace/ | Pairing derives its key from a short code, worth one guess per attempt. |
| RFC 9496, The ristretto255 and decaf448 Groups | https://www.rfc-editor.org/rfc/rfc9496 | The group CPace runs over, with its hash to the group. |
| RFC 8439, ChaCha20 and Poly1305 | https://www.rfc-editor.org/rfc/rfc8439 | Seals the secrets sent once paired. |

## Sources

| Title | Source | Why it applies |
|---|---|---|
| RFC 9110, HTTP Semantics | https://www.rfc-editor.org/rfc/rfc9110 | Range requests, `If-Range`, ETags, and conditional requests. |
| RFC 4918, WebDAV | https://www.rfc-editor.org/rfc/rfc4918 | `PROPFIND` listings of a whole tree. |
| RFC 6762, Multicast DNS | https://www.rfc-editor.org/rfc/rfc6762 | LAN discovery. |
| RFC 6335, IANA Procedures for Service Names and Port Numbers | https://www.rfc-editor.org/rfc/rfc6335 | Section 5.1's service names, which [service.zig](../../ferry/app/service.zig) checks. |
| RFC 6763, DNS-Based Service Discovery | https://www.rfc-editor.org/rfc/rfc6763 | Advertising and browsing `_ferry._tcp`, every app's, and `_ferry-pair._tcp` for offers to pair; never an app's own service type. |
| nginx `ngx_http_autoindex_module` | https://nginx.org/en/docs/http/ngx_http_autoindex_module.html | HTML, JSON, and XML listings. |
| Caddy `file_server` | https://caddyserver.com/docs/caddyfile/directives/file_server | Browse listings, as JSON on request. |
| Apache `mod_autoindex` | https://httpd.apache.org/docs/2.4/mod/mod_autoindex.html | HTML listings and their options. |
