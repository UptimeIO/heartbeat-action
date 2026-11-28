# UptimeIO Heartbeat Action

A GitHub Action that sends start, success and failure heartbeat pings to [UptimeIO](https://uptimeio.com/), so a scheduled workflow that fails or stops running raises an alert.

For how heartbeat monitors work, see the [heartbeat documentation](https://docs.uptimeio.com/monitors/heartbeat).

## Usage

Create a heartbeat monitor in UptimeIO, then store its URL as a repository secret named `HEARTBEAT_URL`. The token in the URL is the only credential, so treat the URL like a password.

```yaml
name: nightly-backup

on:
  schedule:
    - cron: '0 3 * * *'

jobs:
  backup:
    runs-on: ubuntu-latest
    steps:
      - uses: UptimeIO/heartbeat-action@v1
        with:
          url: ${{ secrets.HEARTBEAT_URL }}
          status: start

      - uses: actions/checkout@v4
      - run: ./scripts/backup.sh

      - uses: UptimeIO/heartbeat-action@v1
        if: always()
        with:
          url: ${{ secrets.HEARTBEAT_URL }}
          status: ${{ job.status }}
```

The final step runs even when an earlier step failed. `job.status` is `success`, `failure` or `cancelled`, and the action maps each to the right ping. If the job never runs, no ping arrives and UptimeIO alerts when the heartbeat becomes overdue.

If you only want to report success, use one step at the end of the job:

```yaml
      - uses: UptimeIO/heartbeat-action@v1
        with:
          url: ${{ secrets.HEARTBEAT_URL }}
```

## Inputs

| Input | Required | Default | Description |
| --- | --- | --- | --- |
| `url` | yes | | Heartbeat URL, `https://heartbeat.uptimeio.com/heartbeat/<token>`. Store it as a secret. |
| `status` | no | `success` | `start`, `success`, `failure` or `cancelled`. Accepts `${{ job.status }}` directly. |
| `exit-code` | no | | Integer sent as `exit_code` on success and failure pings. Ignored for `start`. |
| `fail-on-error` | no | `false` | Fail the step if the ping cannot be delivered. When `false`, a warning is logged instead. |

The URL must use `https`. For local testing only, `http://127.0.0.1` and `http://localhost` are also accepted.

| Status | Request |
| --- | --- |
| `start` | `<url>/start` |
| `success` | `<url>` |
| `failure` | `<url>/fail` |
| `cancelled` | nothing is sent |

## Behavior

- **Cancelled runs.** A cancelled run is not a failure, so nothing is sent and a notice is logged. If the run was supposed to report in, the heartbeat goes overdue and alerts as usual.
- **Ping failures do not break your workflow.** If the ping cannot be delivered (network error, HTTP 4xx or 5xx), the action logs a warning and exits successfully. Set `fail-on-error: true` to fail the step instead. Invalid inputs (a bad URL, status or exit code) always fail the step.
- **Timeouts and retries.** Each request times out after 10 seconds. Timeouts and HTTP 408, 429, 500, 502, 503 and 504 responses are retried up to 3 times, using curl's built-in backoff (it honors `Retry-After`). Other errors, such as 400 and 404, are not retried.
- **Rate limits.** UptimeIO accepts 3 pings per 30 seconds per URL, and the Free plan also allows 1 ping per 120 seconds. Pings over the limit get HTTP 429. `/start` has its own limit.
- **Recovery.** A failure ping opens an incident immediately. The incident resolves after 3 consecutive on-time pings.
- **Logs.** The URL is masked in the workflow log and is never printed by the action.

## Troubleshooting

**HTTP 404.** The URL is wrong or the monitor was deleted. Copy the URL from the heartbeat monitor again and update the secret.

**HTTP 429.** You are over the rate limit. Check your plan limits, and make sure the same URL is not pinged by several jobs or in a tight loop.

**No alert arrives.** Check these in order:
1. The step log shows `Heartbeat '...' sent (HTTP 200)`. If it shows a warning instead, follow the message.
2. The secret is available. Workflows triggered by pull requests from forks do not receive secrets, and the action fails with an empty URL error.
3. The workflow actually ran. A disabled schedule, or a repository with no recent activity, stops scheduled workflows, which is the case this action is meant to catch. The alert fires when the heartbeat becomes overdue, not when the workflow is skipped.

## License

MIT. See [LICENSE](LICENSE).
