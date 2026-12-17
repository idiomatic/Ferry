# Security

Ferry parses what other devices, browsers, and hosts on the network send. Each parser of untrusted input has a fuzz target, a test beside it run by `std.testing.fuzz`: plain `zig build test` runs each on its seeds once; `zig build test -Dtest-filter=<name> --fuzz=<runs>` fuzzes one (`-Dtest-filter=fuzz:` all of them). Who's trusted with what is [below](#whos-trusted); bounds past these are findings in [DEVELOPMENT.md](DEVELOPMENT.md#open).

## Who's trusted

* **Trusted:** this device's own storage (its seeds, replicas, and data directory) and its own writes; the person's devices, once certified by the person's signature in a library; members' devices, for what their certificates and owned keys allow, as long as they aren't removed.
* **Not trusted, and bounded:**
  * **Devices not yet proven** (anyone completing the hello): 30 seconds to prove who they are, messages of 1 MiB, 4 requests, answers of 64 KiB, and a membership's frames of 1 MiB (`unverified_frames`), 8 MiB unzipped, never a collection's; 256 connections a server, 32 from one address.
  * **Strangers on the network:** discovery takes 64 services, 8 a host, apart from browsing's 256, and believes nothing a device says of itself but what its sessions prove; pairing's code is worth one guess an attempt, an offer closed after 3 wrong codes from an address and 30 in all.
  * **Members' writes:** admitted only from a member's device not removed, owned keys from their owner alone, each within [CONTRACT.md](CONTRACT.md#data)'s limits (a value 4 MiB, a batch 1,024 writes and 16 MiB of keys', fields', and values' bytes, a batch past it refusing the whole sync, and 32 MiB of batches held back until their devices' certificates come, so a device pulling from a stranger holds little; this device's own transactions signed as several batches within them); what another app of the suite leaves in the common directory, as from the network. **Limit:** a batch over 16 MiB that an older build signed (only a private list or a migration of very large values could have, the API capping apps' at 16 MiB) is refused, failing every sync carrying it, rather than skipped, as one is unlikely to exist.
  * **Browsers:** none reaches Ferry's port; a front-end's requests pass the web's checks (a host no other site can take, no change from another site's page nor without Ferry's request header, a browser on this device or paired as its person's).
* **Unresolved:** what members are trusted with, and devices beyond the LAN ([DEVELOPMENT.md](DEVELOPMENT.md#open)).

## Reporting a vulnerability

Report one privately through GitHub's private vulnerability reporting on [idiomatic/Ferry](https://github.com/idiomatic/Ferry/security/advisories/new), not in a public issue.

## Parsers

| Parser | What it parses | From whom | Bounds | Fuzz target |
| --- | --- | --- | --- | --- |
| `session.accept` | A session's hello: `FRY`, the protocol, an X25519 key | Anyone reaching Ferry's port | 36 bytes, within 10 seconds | [session.zig: a session's hello](src/net/session.zig#L602) |
| `session.initiate` | The hello's answer: a key, the device's ID, its signature | Any device found or added, until its signature checks | 132 bytes, within 10 seconds | [session.zig: a session hello's answer](src/net/session.zig#L619) |
| `Session.receive`, `receiveWithin` | A message's length and its sealed body (ChaCha20-Poly1305) | The other device of a session, anyone completing the hello | 1 MiB until a request proves the device connecting, and 4 requests; answers to it 64 KiB but frames; at most 256 MiB + 4 KiB proved; a request head's 30 seconds in all to prove itself, a minute a message, a minute a mebibyte | [session.zig: a session's messages, sealed](src/net/session.zig#L636) |
| `Session.answer` | An answer's kind, or a refusal's reason | The device answered | As messages | [session.zig: a session's messages, opened, as answers](src/net/session.zig#L670) |
| `sync.readRequest` | A pull's or push's request: device, certificate, time, recipient, version vector, signature | A session's other device, not yet proved | A message's limit; 65,536 vector entries, grown as their bytes come; fresh within 10 minutes | [sync.zig: sync requests](src/net/sync.zig#L1216) |
| `frames.readVector` | A version vector | As requests | 65,536 entries, grown as their bytes come | [frames.zig: version vectors](src/replica/frames.zig#L459) |
| `frames.readSync` | Sync frames (`B`, `O`, `V`, `S`, `E`), gunzipped as read | A pull's answering device (a stranger's up to 1 MiB, a membership's), a member's push, and the suite's other apps' files in the common directory | Unzipped, a stranger's 8 MiB and a member's 1 GiB; a value 4 MiB, a key or field 64 KiB, a batch 1,024 operations and 16 MiB of text (the contract's), batches held back 32 MiB, 65,536 vector entries; nothing kept unless all check out | [frames.zig: sync frames](src/replica/frames.zig#L435); [frames.zig: batches reaching admission, signatures unchecked](src/replica/frames.zig#L442) |
| `libraries.readRequest`, `readAnswer` | Libraries in common: the ask, signed by a person, and the answer | A session's other device | The ask 136 bytes, fresh within 10 minutes, one a session; the answer 4,096 libraries, a name 65,535 bytes, within 64 KiB in all | [libraries.zig: libraries in common, asked and answered](src/net/libraries.zig#L244) |
| `pair.Offer.answer`, `openReply`, a challenge | Pairing: the challenge and reply the sending device reads, the answer the new device does | Anyone on the network; the device offering | A `POST` body 1,024 bytes (128 taken), a challenge 48, a reply 80, each read 256 at most; 3 wrong codes an address, 30 in all; a minute to send | [pair.zig: pairing's messages](src/net/pair.zig#L510) |
| `web.reachable`, `sameOrigin`, `privateHost` | A front-end's request: `Host`, `Origin`, `Sec-Fetch-Site` | Any browser or page reaching the front-end | As the front-end's server takes headers | [web.zig: the web's checks](src/net/web.zig#L193) |
| `browsers.tokenOf` | A browser's `Cookie` | Any browser reaching the front-end | As the front-end's server takes headers | [browsers.zig: a browser's cookie](src/library/browsers.zig#L233) |
| `url.decode`, `within`, `fileUrl` | Percent-encoding, and what lies within a URL | Listings' links, requests' paths, sources' addresses (Freight's) | Their callers' | [url.zig: URLs](src/net/url.zig#L173) |
| `client.sizeOf` | A response's `Content-Range` | A server answering a range (a source's, Freight's) | As `std.http.Client` takes a head | [client.zig: a response's Content-Range](src/net/client.zig#L95) |
| `discover.Service` (`get`, `shownName`, `shownModel`), `Known.names` | What DNS-SD tells of a device: its instance's name, host, and TXT record | Anyone advertising on the network | A TXT record 65,535 bytes; 64 services, 8 a host, resolved within 4 seconds, 256 others kept apart | [discover.zig: devices DNS-SD tells of](src/net/discover.zig#L565) |
| `sync.baseUrl`, `isOwn`, `isRemoved`, `foundUrl` | Devices' instance names and hosts, and URLs added | Anyone advertising on the network; a person adding an address | Their callers' | [sync.zig: devices' names and addresses](src/net/sync.zig#L1245) |
| `shown.Filtered`, `line`, `value`, `names` | Text from others shown: names, paths, and messages the command line writes and logs, each value on its line, and a request's path the server logs | Other devices, files' names, and anyone reaching Ferry's server | A logged path 256 bytes; a character held across writes 4 bytes | [shown.zig: text from others, shown](src/shown.zig#L349) |
| `common_dir.parse` | A file's name in the suite's common directory (its contents are sync frames, above) | The suite's other apps on this device | A file 16 MiB; files go after a month | [common_dir.zig: the common directory's file names](src/replica/common_dir.zig#L369) |

## Not fuzzed here

* **The standard library's parsers:** HTTP heads (`std.http.Server`, in Ferry's server's 16 KiB buffer within 30 seconds; `std.http.Client`), gzip (`std.compress.flate`), and IP addresses, which Ferry's parsers call on what they take.
* **This device's own files:** its seeds, paired browsers, port, local values, and a migration's replica, written by its own apps alone.
