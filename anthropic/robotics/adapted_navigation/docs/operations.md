# Operations

## Execution modes

| RUN_KIND | MODE | Provider |
|---|---|---|
| interactive | replay | Local verified captures only |
| interactive | live | Automatic Messages on eligible incidents |
| interactive | offline | Neither provider |
| test | replay or offline | No billable requests |
| test | live | Refused at startup |

Start with [Replay](../README.md#quick-start) or [configure Live](../README.md#live) with your own key. Click **Run Demo** for the whole sequence. To inspect each result at your own pace, use **Run** for [each scenario](scenarios.md#controls). There is no pause button. After the demo finishes or fails, **Reset scenario** returns you to setup.

The runtime image includes the release, compiler and Replay files. The separate test image includes the build tools and Chromium. Only Replay loads the adapter for recorded responses.

Interactive Replay publishes a loopback port on a Docker bridge. An inherited Linux seccomp filter blocks outbound connections and non-stream sockets for the Erlang VM and its children. Administrative shells and Docker health checks run outside that filter. A Live session that switches to local execution keeps its network access.

## Data and verification

**Copy Live records before switching modes or running `make down`.** Removing a container deletes its writable files. This untested example saves a copy in a timestamped directory on the host.

```sh
destination="_checkouts/runs/default/reports/live-$(date -u +%Y%m%dT%H%M%SZ)"
mkdir -p "$destination"
docker compose -f docker/compose.yaml cp \
    anthropic-adapted-navigation:/app/_checkouts/runs/default/tests/live/. "$destination/"
```

Keep these files private. They can contain source and tool inputs. Compare `turns.jsonl`, `validation.jsonl` and `usage.jsonl` with [server logs](#console-logs). Check Anthropic Console for billing.

`make test` and `make check` use a separate Compose project with the suffix `-navigation-tests` and an internal network. Both exclude the API key. Tests cover movement, reservations, unsafe code, transport failures and robot recovery. The full check also verifies the dependency lock, runs xref, parses diagrams and exercises the UI in Chromium.

To reproduce a failure, keep the fixture, task IDs, starting policy and obstacle coordinates. Record the tick, map revision and any seed reported by the test. The 375 ms clock schedules simulation steps. Browser rendering and model latency vary. Run Demo picks three random cells, so record those positions too.

## Replay provenance

The [manifest](../test/fixtures/replay/manifest.json) identifies a Live run on 2026-12-29 using `claude-sonnet-5-6`. Learn and Self-heal each contain one Coordinator instruction, one Coder submission and one Reviewer approval. Scale reuses the installed module.

To replace a recording, preserve the old set first.

1. Select a successful Live run. Verify the model, UTC date, prompt revision, validation results and activation. Exclude synthetic responses, credentials, headers, reasoning and transport dumps.
2. Keep the ordered tool calls in each chapter’s `turns.json`. Save the exact Coder input bytes in `01/adapted_navigation_motion.erl.txt` for attempt 1, then `02/` and `03/` if needed. The input can be a function body or edits.
3. Verify the uppercase SHA-256 values. `turns_sha256` covers the complete `turns.json` file. Each submission’s `source_sha256` covers its input file. The chapter’s `source_sha256` and Reviewer’s `candidate_id` cover the **assembled module**. The Self-heal `base_sha256` must match the approved Learn module.
4. Rebuild with `make replay` and run the demo. Check the loaded versions, completed deliveries and zero API requests. Run `make check` before publishing.

Hashes detect changes relative to the manifest. Anyone with write access can replace both the files and the manifest. Review their origin separately.

## Troubleshooting

| Symptom | Action |
|---|---|
| Missing key, model or HTTP 401 | Check the exported ANTHROPIC_API_KEY, workspace permissions and ANTHROPIC_MODEL. Keep the key out of logs. |
| HTTP 429 or timeout | Inspect limits in Anthropic Console. The SDK does not retry automatically. The UI displays a sanitized failure category or HTTP status. |
| Invalid tool response | Check role, stage, complete tool block and field names. Do not edit Claude's source. |
| Missing validation VM or OTP mismatch | Rebuild from the pinned Dockerfile. Check the packaged erl and compiler. |
| Stale revision or busy | Wait for the latest snapshot before retrying the edit. |
| Unsafe candidate or busy old code | Keep the fleet paused. Inspect the validation result and previous version. Never force purge. |
| Browser stops updating | Reload to receive a full snapshot. Check the connection indicator and container health. |
| Port unavailable | Stop the conflicting listener or set ADAPTED_NAVIGATION_PORT before starting. |
| No route | Inspect obstacles and stalled robots. Reset the scenario to edit the map again. |

## Qualification limits

The recordings show two successful upgrades on specific maps. A new Live run may produce different code. Recovery from a manager crash during installation, long-running traffic and portability across platforms remain unverified. Never use this example to control physical equipment.

## Console logs

Run `make logs` in a second terminal with the same Compose project name as the running service. Ctrl+C stops following logs. Application messages use OTP Logger at info level. For per-tick positions and traffic coordination start Replay with `NAV_LOG_LEVEL=debug make replay`. Docker may prefix the service name. Compare the application timestamp ending in Z with the UTC journals. The last three digits of the six fractional digits are zero for millisecond events.

Live request logs show the role, model, elapsed time, token counts and stop category. Console logs omit tool arguments, source, credentials and reasoning. Private JSONL records include an RFC 3339 UTC `at` field for recording time. WebSocket event pairs contain Unix milliseconds and the tick message.
