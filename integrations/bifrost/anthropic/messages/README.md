# Anthropic Erlang SDK through Bifrost

![Claude through Bifrost, terminal demo](assets/bifrost-claude-terminal.gif)

Each Docker run sends one buffered Messages request through the local gateway
to the real Anthropic API. The runner allows 128 output tokens and sets zero
retries and no fallback.

```text
anthropic_to_claude --> Anthropic Erlang SDK -- HTTPS --> NGINX -- HTTP --> Bifrost -- HTTPS --> Anthropic
```

The [Anthropic Erlang SDK](https://github.com/scalicon/anthropic-sdk-erlang)
uses the `/anthropic` endpoint of the gateway and verifies the temporary CA at
NGINX. [Bifrost AI Gateway](https://docs.getbifrost.ai/overview) receives the
provider key. The private Compose gateway uses a fixed SDK placeholder and
publishes no host ports. A named Bifrost route (`claude-live`) is backed by the
Anthropic HTTPS API. It allows buffered requests (Bifrost converts
`/anthropic/v1/messages` to a `responses` request) and disables model listing.

## First run

Use Docker Engine or Desktop with Compose v2.20+ and Bash. From the cookbook
root, enter the integration directory.

```sh
cd integrations/bifrost/anthropic/messages
```

```sh
export ANTHROPIC_API_KEY='replace-with-your-anthropic-key'
ANTHROPIC_MODEL=claude-haiku-5-5 ./run.sh
```

Or read a single-line key from a file at a path you choose. Save it with an LF
line ending.

```sh
ANTHROPIC_API_KEY="$(cat -- "$HOME/.config/ai-keys/anthropic.txt")" &&
  export ANTHROPIC_API_KEY &&
  ANTHROPIC_MODEL=claude-haiku-5-5 ./run.sh
```

Set `ANTHROPIC_MODEL` to override the default. Use a bare model ID such as
`claude-haiku-5-5`.

Run one operation at a time from this checkout. A second run or manual cleanup
exits with a lock message before changing Docker resources.

## Output and cleanup

The app calls `anthropic_client_messages:create/2` with this exact user message:

> Greet the Erlang crew like a cheerful pirate. Reply in English in one short sentence, without Markdown.

The SDK sends the buffered Messages request over HTTPS to local NGINX, which
forwards it to Bifrost over HTTP. Bifrost calls the Anthropic API.

The example below shows a live response. Response text varies by run. The
`Run results:` line gives the audit directory.

```text
[5/5] Response
Message metadata: #{<<"id">> => <<"msg_...">>, <<"model">> => <<"claude-haiku-5-5">>, ...}
Anthropic Claude response (claude-haiku-5-5):
Ahoy there, me hearty Erlang crew, may your processes sail smooth and your messages never be lost at sea!
Run results: .../_checkout/audit/anthropic.A1b2C3d4
```

The printed directory contains `request.log` and `cleanup.log`. On exit,
including failure or Ctrl-C, the runner removes its Compose resources and
unused images acquired for this run. It preserves pre-existing images, images
in use by other containers, and the shared BuildKit cache.

| Symptom | Check |
| --- | --- |
| Missing or malformed key | Export `ANTHROPIC_API_KEY`. Use one line with no CR or LF. |
| Docker error | Start Docker and check `docker info` and `docker compose version`. |
| HTTP 401 | Check that the provider key is valid. |
| HTTP 404 | Check the model ID and account access. |
| HTTP 429 | Check provider quota and rate limits. |
| TLS or readiness failure | Check `containers.log` and `cleanup.log` in the printed directory. |

If an abrupt exit leaves `_checkout/docker/operation.lock`, use `readlink` on
that path to see the owner PID (the number after `pid-`). Before removing the
lock with `rm _checkout/docker/operation.lock`, confirm that the owner and its
Docker commands have stopped and that nobody is starting a run or cleanup.

If cleanup reports a failure, retry it in the same Docker context after Docker
is available. Use the directory printed by your run.

```sh
bash docker/cleanup.sh ./_checkout/audit/anthropic.A1b2C3d4
cat ./_checkout/audit/anthropic.A1b2C3d4/cleanup.log
```

The buffered text route returned HTTP 200 for `claude-haiku-5-5` on
`linux/arm64`. The verification covers this single Messages scenario.
Execution on `linux/amd64` is **NOT RUN**.
[Claude model documentation](https://platform.claude.com/docs/en/models/haiku-5-5/overview)

The Docker files pin OTP 29.2, Bifrost v2.5.0, and NGINX 1.30.3 by digest. The
rebar lock pins the Anthropic Erlang SDK 0.1.0.

## License

Apache-2.0, see [LICENSE](../../../../LICENSE).
