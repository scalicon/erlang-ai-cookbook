# Anthropic PID to PID

![A dialogue of alpha and beta about cars started from ./run.sh, terminal demo](assets/pid_to_pid.gif)

Two Erlang processes, `alpha` and `beta`, each with its own Claude chat, that
talk to each other, built on [anthropic-sdk-erlang](https://github.com/scalicon/anthropic-sdk-erlang) 0.1.0.
You give a topic: `alpha`, the inventor, proposes something new, and `beta`, the
critic, looks for its weak points.

```text
pid_to_pid_sup (one_for_all)
├── alpha   inventor ─┐
└── beta    critic   ─┴─ gen_server (pid_to_pid_chat)

topic --> alpha <0.117.0> -- reply --> beta <0.118.0>
                 ^                          |
                 +---------- reply ---------+
```

Both processes run the same module. A reply of one process is sent straight to
the other as an Erlang message, where it becomes a user message in that chat.
There is no coordinator in between. All SDK calls go through
`pid_to_pid_llm_client:chat/3`.

## Running

Needs Docker with Compose and Bash, no local Erlang. From the cookbook root:

```sh
cd anthropic/pid_to_pid
export ANTHROPIC_API_KEY=sk-ant-...
./run.sh
```

```text
Topic> Cars

alpha <0.117.0> inventor> Here's a bold idea: cars that grow a living moss skin, soaking up city smog and glowing softly at night. Each parked car becomes a tiny park, cooling the street as it cleans the air.

beta <0.118.0> critic> Who pays to water and weed a moss coat on a car that's parked outside a shop for eight hours? Owners will hate the upkeep, and a neglected shell of dead moss will look like a rotting roof on wheels. ...

...

[The dialogue has ended]

Topic> /exit
```

`ANTHROPIC_MODEL` selects the model, `claude-haiku-5-5` by default:

```sh
ANTHROPIC_MODEL=claude-opus-5-5 ./run.sh
```

| Input | What it does |
| --- | --- |
| a topic and Enter | Starts a dialogue and prints every reply with the name and the PID of its process. |
| Shift+Enter, Option+Enter or Ctrl-J | Starts a new line in the same topic. |
| Left and Right, Home and End | Move the cursor inside the topic. |
| Ctrl+Up and Ctrl+Down | Move between the lines of the topic. |
| Up and Down | Bring back the topics entered earlier. |
| an empty topic | Asks for a topic again. |
| `/exit` | Stops the node. |
| Ctrl-C | Stops the node at once, also in the middle of a dialogue. |

The processes answer in the language of the topic. Pasted text with several
lines is taken as a separate topic for every line.

### From the Erlang shell

Needs Erlang/OTP 27+ and rebar3:

```sh
export ANTHROPIC_API_KEY=sk-ant-...
rebar3 shell
```

`pid_to_pid:talk/2` takes the topic and a function that is called with every
reply. It returns when the dialogue has ended:

```erlang
1> Print = fun(Name, Pid, Text) -> io:format("~p ~p: ~ts~n~n", [Name, Pid, Text]) end.
2> pid_to_pid:talk(<<"A new kind of umbrella">>, Print).
```

Run one dialogue at a time: a new one takes both processes over from the
dialogue that is still going on.

## Messages between the processes

| Message | From, to | Meaning |
| --- | --- | --- |
| `{join, Ref, Listener}` (call) | caller to both | Join the dialogue `Ref` with an empty history. |
| `{tell, Ref, Text, RepliesLeft}` (cast) | caller to `alpha`, then between `alpha` and `beta` | Reply to `Text`. |
| `{reply, Ref, Name, Pid, Text}` | both to the caller | A reply to print. |
| `{finished, Ref}` | the last one to reply, to the caller | No replies are left. |
| `{failed, Ref, Name, Reason}` | the process whose request failed, to the caller | The dialogue has ended with an error. |

## History

Each process keeps only its own chat, so the two histories mirror each other:
what is an `assistant` message for `alpha` is a `user` message for `beta`. Only
`alpha` sees the topic; `beta` learns it from what `alpha` says.

Both processes remember the whole dialogue while it goes on. Every topic starts
with empty histories, so the dialogues do not affect each other. The histories
live only in the memory of the two processes and are not written to disk.

## Token usage

The Messages API is stateless, so every request carries the whole history of one
chat, and input tokens grow with every reply until the dialogue ends. The dialogue
is kept small by:

- the system prompts, which ask for 1 to 3 short sentences, at most 40 words. The model
  may go slightly over;
- `replies`, the number of replies in a dialogue, which is also the number of
  API requests;
- `effort` set to `low`, which reduces the thinking before a reply;
- `max_tokens`, a hard limit for one reply together with its thinking.

## Roles

The titles and the system prompts are in `src/pid_to_pid_role.erl`. Change them to
stage another dialogue, for example an optimist and a sceptic, or a detective and
a suspect.

## Errors

A failed request or a crashed process ends the dialogue, and the next topic is
asked for:

```text
[alpha failed: {http_error,401,#{...}}]
```

| Reason | Cause |
| --- | --- |
| `{http_error,<status>,<body>}` | The API answered with an error: `401` for a wrong key, `404` for an unknown model, `429` for rate limits. |
| `{empty_answer,<stop_reason>}` | The answer contains no text, for example because thinking used up `max_tokens`. |
| `{crashed,<reason>}` | The process died. The supervisor restarts both processes with new PIDs and empty histories. |

To see a restart, kill a process in the middle of a dialogue:

```erlang
3> spawn(fun() -> timer:sleep(500), exit(whereis(beta), kill) end),
   pid_to_pid:talk(<<"A new kind of umbrella">>, Print).
{error,{beta,{crashed,killed}}}
```

`./run.sh` exits with status 2 before starting anything when
`ANTHROPIC_API_KEY` is missing or spans several lines, the model ID contains
unexpected characters, there is no terminal, or Docker is not running.

## Docker resources

The key is passed to the container as an environment variable and is not written
to any file. When the node stops, the Compose resources and the images acquired
for the run are removed. The printed `_checkout/audit/anthropic.*` directory
keeps `run.log` and `cleanup.log`, without the dialogue. If cleanup fails, retry
it with `bash docker/cleanup.sh <that directory>`.

One checkout runs one node at a time; a second `./run.sh` stops with a lock
message. If a killed run left the lock behind, make sure that nothing is running
and remove `_checkout/docker/operation.lock`.

## Configuration

The `env` section of `src/pid_to_pid.app.src`:

| Key | Default | Meaning |
| --- | --- | --- |
| `model` | `<<"claude-haiku-5-5">>` | Model ID for both processes. `./run.sh` sets it from `ANTHROPIC_MODEL`. |
| `replies` | `10` | Replies of both processes together in one dialogue. |
| `effort` | `<<"low">>` | How much the model thinks before a reply. Models without the effort setting, such as Claude Haiku 4.5, reject the request. |
| `max_tokens` | `2000` | Upper bound on the output tokens of one reply, thinking included. |
| `recv_timeout` | `60000` (1 min) | Milliseconds the SDK waits for the API response of a single request. |

## License

Apache-2.0, see [LICENSE](../../LICENSE).
