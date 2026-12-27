# Anthropic Erlang Shell Stream Bot

![Two questions and streamed answers in the Erlang Shell Stream Bot started from ./run.sh, terminal demo](assets/shell_stream_bot.gif)

An Erlang Shell Bot that streams the answers of Claude to the terminal, built on
[anthropic-sdk-erlang](https://github.com/scalicon/anthropic-sdk-erlang) 0.1.0.
Type a message and watch the answer appear while Claude writes it. Claude sees
the whole conversation with every message.

```text
shell_stream_bot_cli -- shell_stream_bot:send/3 -- Anthropic Erlang SDK -- HTTPS --> Anthropic
         ^                        |
         +---- text fragments ----+
```

[Anthropic Erlang Shell Bot](../shellbot/) is the same bot without streaming: it
prints each answer as a whole.

## Running

Needs Docker with Compose and Bash, no local Erlang. From the cookbook root:

```sh
cd anthropic/shell_stream_bot
export ANTHROPIC_API_KEY=sk-ant-...
./run.sh
```

```text
You> Hi! My name is Oleg and my favourite colour is green.

Claude> Nice to meet you, Oleg!

You> What is my name and favourite colour?

Claude> Oleg, green.

You> /exit
```

`ANTHROPIC_MODEL` selects the model, `claude-haiku-5-5` by default:

```sh
ANTHROPIC_MODEL=claude-opus-5-5 ./run.sh
```

| Input | What it does |
| --- | --- |
| a message and Enter | Sends the message with the history and prints the answer as it arrives. |
| Shift+Enter, Option+Enter or Ctrl-J | Starts a new line in the same message. |
| Left and Right, Home and End | Move the cursor inside the message. |
| Ctrl+Up and Ctrl+Down | Move between the lines of the message. |
| Up and Down | Bring back the messages sent earlier. |
| an empty message | Asks for a message again. |
| `/exit` | Stops the bot. |
| Ctrl-C | Stops the bot at once, also in the middle of an answer. |

Shift+Enter works in terminals that send `Esc Enter` for it, such as the
terminal of JetBrains IDEs. Most others send the same code as for Enter; use
Ctrl-J there.

Pasted text with several lines is sent as a separate message for every line.

## Streaming

`shell_stream_bot:send/3` takes the message, the history and a function that is
called with every fragment of text:

```erlang
shell_stream_bot:send(<<"Hello!">>, [], fun io:put_chars/1).
```

It opens the stream with `anthropic_client_messages:stream/2` and reads it event
by event with `anthropic_message_stream:next/1`:

| Event | What happens |
| --- | --- |
| `{ok, #{type := text, text := Text}, Next}` | `Text` is passed to the function and printed. |
| `{ok, _, Next}` | Any other event is skipped. |
| `eos` | The answer has ended. `anthropic_message_stream:get_final_message/1` returns the complete message for the history. |
| `{error, Reason}` | The answer has failed. |

The client and the stream are closed after every answer, also after a failure.

## History

The Messages API is stateless, so `shell_stream_bot:send/3` sends all previous
messages and answers with each new one. The history lives only in the memory of
the running bot: it is not written to disk, and every `./run.sh` starts a new
conversation.

The number of input tokens, and the price of a message, grow with the length of
the conversation. When it no longer fits the context window of the model, the
API returns an error; restart the bot then.

## Errors

A failed request does not stop the bot. The reason is printed, the message is
left out of the history, and you can send it again:

```text
Claude>
[Failed: {http_error,404,#{...}}]
[The message is not in the history, send it again]
```

A stream can also fail in the middle of an answer. The text printed before the
error stays on the screen, but it is not in the history either.

| Reason | Cause |
| --- | --- |
| `{http_error,<status>,<body>}` | The API answered with an error: `401` for a wrong key, `404` for an unknown model, `429` for rate limits. |
| `incomplete_message` | The connection ended before the answer was complete. |
| `{empty_answer,<stop_reason>}` | The answer contains no text. |

`[The answer was cut off at max_tokens]` after an answer means that it reached
the `max_tokens` limit. It stays in the history, so you can ask to continue.

`./run.sh` exits with status 2 before starting anything when
`ANTHROPIC_API_KEY` is missing or spans several lines, the model ID contains
unexpected characters, there is no terminal, or Docker is not running.

## Docker resources

The key is passed to the container as an environment variable and is not written
to any file. When the bot stops, the Compose resources and the images acquired
for the run are removed. The printed `_checkout/audit/anthropic.*` directory
keeps `run.log` and `cleanup.log`, without the messages. If cleanup fails, retry
it with `bash docker/cleanup.sh <that directory>`.

One checkout runs one bot at a time; a second `./run.sh` stops with a lock
message. If a killed run left the lock behind, make sure that no bot is running
and remove `_checkout/docker/operation.lock`.

## Configuration

The `env` section of `src/shell_stream_bot.app.src`:

| Key | Default | Meaning |
| --- | --- | --- |
| `model` | `<<"claude-haiku-5-5">>` | Model ID. `./run.sh` sets it from `ANTHROPIC_MODEL`. |
| `max_tokens` | `8000` | Upper bound on the output tokens of one answer. |
| `recv_timeout` | `60000` (1 min) | Milliseconds the SDK waits for the next part of the stream, not for the whole answer. |

## License

Apache-2.0, see [LICENSE](../../LICENSE).
