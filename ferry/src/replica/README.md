# Replica

A replica ([replica.zig](replica.zig)): operations in SQLite, signed in Merkle batches and synced as frames; the stores built on them are [library's](../library/README.md).

## Certificates

* **Certificates' verdicts** ([replica.zig](replica.zig), `verifyCertificate`) are kept, a few hundred, by a hash of what was verified, as one can't change for the same bytes and names and statuses check every device's at each read.
