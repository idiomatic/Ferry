# Specifications

External specifications Freight relies on, linked, not collected; Ferry's are in [its index](../../../ferry/docs/specifications/README.md).

## Sources

| Title | Source | Why it applies |
|---|---|---|
| RFC 9110, HTTP Semantics | https://www.rfc-editor.org/rfc/rfc9110 | Range requests, `If-Range`, ETags, and conditional requests. |
| RFC 4918, WebDAV | https://www.rfc-editor.org/rfc/rfc4918 | `PROPFIND` listings of a whole tree. |
| nginx `ngx_http_autoindex_module` | https://nginx.org/en/docs/http/ngx_http_autoindex_module.html | HTML, JSON, and XML listings. |
| Caddy `file_server` | https://caddyserver.com/docs/caddyfile/directives/file_server | Browse listings, as JSON on request. |
| QuickTime File Format | https://developer.apple.com/documentation/quicktime-file-format | Atoms' layout (`moov`, `trak`, `mdhd`, `hdlr`, `stsd`, `udta`), `meta` and `ilst` items and their data types. |
| ISO/IEC 14496-12, ISO base media file format | https://www.iso.org/standard/83102.html | MP4's boxes as ISO defines them (64-bit sizes, a size of 0 to the end); not freely available. |
| ISO/IEC 14496-1, MPEG-4 Systems | https://www.iso.org/standard/55688.html | `esds`' descriptors (`ES_Descriptor`, `DecoderConfigDescriptor`'s average rate); not freely available. |
| Nero chapters (`chpl`) | https://github.com/FFmpeg/FFmpeg/blob/master/libavformat/movenc.c | No published specification: FFmpeg's `mov_write_chpl_tag` writes the layout read (version, four bytes, a count, then each start in 100 ns and title). |
| Apache `mod_autoindex` | https://httpd.apache.org/docs/2.4/mod/mod_autoindex.html | HTML listings and their options. |
