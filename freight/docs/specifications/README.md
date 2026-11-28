# Specifications

External specifications Freight relies on, linked, not collected; Ferry's are in [its index](../../../ferry/docs/specifications/README.md).

## Sources

| Title | Source | Why it applies |
|---|---|---|
| RFC 9110, HTTP Semantics | https://www.rfc-editor.org/rfc/rfc9110 | Range requests, `If-Range`, ETags, and conditional requests. |
| RFC 4918, WebDAV | https://www.rfc-editor.org/rfc/rfc4918 | `PROPFIND` listings of a whole tree. |
| nginx `ngx_http_autoindex_module` | https://nginx.org/en/docs/http/ngx_http_autoindex_module.html | HTML, JSON, and XML listings. |
| Caddy `file_server` | https://caddyserver.com/docs/caddyfile/directives/file_server | Browse listings, as JSON on request. |
| Apache `mod_autoindex` | https://httpd.apache.org/docs/2.4/mod/mod_autoindex.html | HTML listings and their options. |
