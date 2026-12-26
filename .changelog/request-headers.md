### Added
- `Request.headers` and `Request.header(_:)` (NetworkServer): the request's header fields, for cookies, authorization,
  referrers and virtual hosts. WebSocket routes get the upgrade request's. `Request.init` takes them, empty by default.
