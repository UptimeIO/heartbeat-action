# Changelog

## v1.0.0

- Initial release.
- Sends start, success and failure heartbeat pings to UptimeIO.
- Accepts GitHub's `job.status` values; `cancelled` sends nothing.
- Optional `exit-code` input, validated before sending.
- Ping failures only warn unless `fail-on-error` is true.
