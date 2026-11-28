# heartbeat-action

Ping an [UptimeIO](https://uptimeio.com/) heartbeat monitor from GitHub Actions. Get alerted when a scheduled workflow fails, or silently stops running.

## Usage

Add the monitor's ping URL as a repo secret (`HEARTBEAT_URL`). The token is in the URL, so treat it like a password.

```yaml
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

      - uses: actions/checkout@v7
      - run: ./scripts/backup.sh

      - uses: UptimeIO/heartbeat-action@v1
        if: always()
        with:
          url: ${{ secrets.HEARTBEAT_URL }}
          status: ${{ job.status }}
```

`if: always()` makes the last step run on failure too, and `job.status` picks the right ping. If the workflow never runs, no ping arrives and the monitor goes overdue.

Success only:

```yaml
      - uses: UptimeIO/heartbeat-action@v1
        with:
          url: ${{ secrets.HEARTBEAT_URL }}
```

## Inputs

| Name | Default | |
| --- | --- | --- |
| `url` | required | Ping URL, `https://heartbeat.uptimeio.com/heartbeat/<token>` |
| `status` | `success` | `start`, `success`, `failure`, `cancelled` (same values as `job.status`) |
| `exit-code` | | Sent as `?exit_code=` on success/failure |
| `fail-on-error` | `false` | Fail the step if the ping can't be delivered |

| `status` | Request |
| --- | --- |
| `start` | `GET <url>/start` |
| `success` | `GET <url>` |
| `failure` | `GET <url>/fail` |
| `cancelled` | none |

## Notes

- A failed ping logs a warning and doesn't fail your job, unless you set `fail-on-error: true`. Bad inputs always fail.
- Cancelled runs send nothing. They aren't failures.
- curl uses a 10s timeout and `--retry 3`, which retries timeouts, 408, 429 and 5xx.
- Rate limit: 3 pings per 30s per URL, and 1 per 120s on the Free plan. `/start` is counted separately.
- `/fail` opens an incident right away. It resolves after 3 on-time pings.
- The URL is masked in logs.
- HTTPS only. `http://localhost` and `http://127.0.0.1` are allowed for tests.

## Troubleshooting

- **404**: wrong URL, or the monitor was deleted. Copy it again.
- **429**: rate limited. Check whether more than one job pings the same URL.
- **Empty `url`**: secrets aren't passed to workflows run from fork PRs.
- **No alert after a missed run**: alerts fire when the heartbeat is overdue (interval + grace), not when the schedule is skipped. GitHub disables schedules on repos with no activity for 60 days, which is one of the cases this catches.

Docs: https://docs.uptimeio.com/monitors/heartbeat

## License

MIT
