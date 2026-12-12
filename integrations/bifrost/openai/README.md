# OpenAI Erlang SDK through Bifrost

![Claude through Bifrost, terminal demo](assert/bifrost-claude-terminal.gif)

Each Docker run sends one buffered Chat Completions request through the local
gateway to the real Anthropic or OpenAI API.
The runner allows 128 output tokens and sets zero retries and no fallback.

```text
openai_to_claude --+
                   +--> OpenAI Erlang SDK -- HTTPS --> NGINX -- HTTP --> Bifrost
openai_to_openai --+                                                        |
                                                                            +-- HTTPS --> Anthropic
                                                                            +-- HTTPS --> OpenAI
```

The [OpenAI Erlang SDK](https://github.com/scalicon/openai-erlang) uses the
OpenAI-compatible `/openai` endpoint and verifies the temporary CA at NGINX.
[Bifrost AI Gateway](https://docs.getbifrost.ai/overview) receives the provider key. The private Compose gateway
uses a fixed SDK placeholder and publishes no host ports. Each mode selects
a named Bifrost route backed by the corresponding provider HTTPS API. The
routes allow buffered Chat Completions and disable model listing.

## First run

Use Docker Engine or Desktop with Compose v2.20+ and Bash. From the cookbook
root, enter the integration directory.

```sh
cd integrations/bifrost/openai
```

**Claude**

```sh
export ANTHROPIC_API_KEY='replace-with-your-anthropic-key'
ANTHROPIC_MODEL=claude-haiku-5-5 ./run.sh claude
```

Or read a single-line key from a file at a path you choose. Save it with an LF line ending.

```sh
ANTHROPIC_API_KEY="$(cat -- "$HOME/.config/ai-keys/anthropic.txt")" &&
  export ANTHROPIC_API_KEY &&
  ANTHROPIC_MODEL=claude-haiku-5-5 ./run.sh claude
```

**OpenAI**

```sh
export OPENAI_API_KEY='replace-with-your-openai-key'
OPENAI_MODEL=gpt-5.4-mini ./run.sh gpt
```

Or read a single-line key from a file at a path you choose.

```sh
OPENAI_API_KEY="$(cat -- "$HOME/.config/ai-keys/openai.txt")" &&
  export OPENAI_API_KEY &&
  OPENAI_MODEL=gpt-5.4-mini ./run.sh gpt
```

Set `ANTHROPIC_MODEL` for Claude or `OPENAI_MODEL` for GPT to override the
default. Use a bare model ID such as `claude-haiku-4-5-20251001`.

Each mode uses only its own provider credentials and model. With both configured,
use `&&` to start GPT after Claude and its cleanup succeed.

```sh
export ANTHROPIC_API_KEY='replace-with-your-anthropic-key'
export ANTHROPIC_MODEL='claude-haiku-5-5'
export OPENAI_API_KEY='replace-with-your-openai-key'
export OPENAI_MODEL='gpt-5.4-mini'
./run.sh claude && ./run.sh gpt
```

Run one operation at a time from this checkout. A second run or manual cleanup
exits with a lock message before changing Docker resources.

## Output and cleanup

Both apps call `openai_chat_completions:create/2` with this exact user message:

> Greet the Erlang crew like a cheerful pirate. Reply in English in one short sentence, without Markdown.

The SDK sends the buffered Chat Completions request over HTTPS to local
NGINX, which forwards it to Bifrost over HTTP. Bifrost calls the Anthropic API
for `claude` or the OpenAI API for `gpt`.

The examples below show live responses. Response text varies by run.
The `Run results:` line gives the audit directory.

```text
[5/5] Response
Anthropic Claude response (claude-haiku-5-5):
Ahoy there, me hearties of the Erlang crew, set sail and may your processes never crash!
Run results: .../_checkout/audit/openai.A1b2C3d4
```

```text
[5/5] Response
OpenAI response (gpt-5.4-mini):
Ahoy, Erlang crew, may yer code be sturdy, yer mailboxes swift, and yer bugs walk the plank!
Run results: .../_checkout/audit/openai.E5f6G7h8
```

The printed directory contains `request.log` and `cleanup.log`. On exit,
including failure or Ctrl-C, the runner removes its Compose resources and
unused images acquired for this run. It preserves pre-existing images, images
in use by other containers, and the shared BuildKit cache.

| Symptom | Check |
| --- | --- |
| Missing or malformed key | Export the selected provider key. Use one line with no CR or LF. |
| Docker error | Start Docker and check `docker info` and `docker compose version`. |
| HTTP 401 | Check that the selected provider key is valid. |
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
bash docker/cleanup.sh ./_checkout/audit/openai.A1b2C3d4
cat ./_checkout/audit/openai.A1b2C3d4/cleanup.log
```

Both buffered text routes returned HTTP 200 on `linux/arm64`.
Anthropic returned `claude-haiku-5-5`, and OpenAI resolved `gpt-5.4-mini`
to `gpt-5.4-mini-2026-03-17`. The verification covers this single
Chat Completions scenario per provider. Execution on `linux/amd64` is **NOT RUN**.
[Claude model documentation](https://platform.claude.com/docs/en/models/haiku-5-5/overview) ·
[OpenAI model documentation](https://developers.openai.com/api/docs/models/gpt-5.4-mini)

The Docker files pin OTP 29.2, Bifrost v2.5.0, and NGINX 1.30.3 by digest.
Both rebar locks pin OpenAI Erlang SDK `main` at
`4a1fc0e41c017d4564426819d4405576f264da6d`.
