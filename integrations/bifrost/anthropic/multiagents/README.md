# Anthropic Multiagents

![Three-agent pipeline started from ./run.sh with a task and no files, terminal demo](assets/shell-multiagents-task.gif)

A demo of a three-agent AI development pipeline on Erlang/OTP, built on
[anthropic-sdk-erlang](https://github.com/scalicon/anthropic-sdk-erlang) 0.1.0.

```
multiagents_sup (one_for_one)
├── multiagents_agent_architect   ─┐
├── multiagents_agent_coder        ├─ gen_server (multiagents_agent_worker), process name = role module
├── multiagents_agent_refactor    ─┘
└── multiagents_agent_orchestrator    gen_statem: idle → architect → coder → refactor → idle
```

The orchestrator sends an agent `cast {run, self(), Ref, Ctx}` and receives
`{agent_result, Ref, {ok, Text} | {error, Reason}}`. The context `Ctx` grows
with every step: `task` → `+plan` → `+code`. All SDK calls go through
`multiagents_llm_client:chat/2`. Every module name starts with the project name,
`multiagents`.

## Running

There are three ways to run the pipeline. In each of them the generated code is
loaded into the node and can be called right after the run:

1. [A task without files](#a-task-without-files): `./run.sh`, answer the
   questions, then an empty task opens an Erlang shell.
2. [A task with files](#a-task-with-files): `./run.sh`, the same questions with
   existing files attached, then an empty task opens an Erlang shell.
3. [Straight from the Erlang shell](#from-the-erlang-shell): `./run.sh shell`
   (through Bifrost) or `rebar3 shell` (directly, bypassing Bifrost), and
   `multiagents:run/1,2` is called by hand.

### In Docker through Bifrost

Needs Docker with Compose and Bash, no local Erlang. From the cookbook
root, enter the project directory, then `./run.sh` builds the image, starts the
[Bifrost AI Gateway](https://docs.getbifrost.ai/overview) behind NGINX with a
temporary CA and asks for tasks:

```text
multiagents -- Anthropic Erlang SDK -- HTTPS --> NGINX -- HTTP --> Bifrost -- HTTPS --> Anthropic
```

```sh
cd integrations/bifrost/anthropic/multiagents
export ANTHROPIC_API_KEY=sk-ant-...
ANTHROPIC_MODEL=claude-haiku-5-5 ./run.sh
```

Only Bifrost receives the provider key; the app container gets a placeholder.
`ANTHROPIC_MODEL` overrides the model. Each task runs the three agents, prints
the final answer and asks for the next task. An empty task opens an Erlang
shell on the same node, where the generated modules are already loaded.
`multiagents_agent_cli:tasks().` in the shell goes back to the questions with the loaded
modules kept, so you can alternate between tasks and checks. Leaving the shell
with `q().` stops the node and removes the Compose resources and the images
acquired for the run; the printed `_checkout/audit/anthropic.*` directory keeps `run.log`
and `cleanup.log`. If cleanup fails, retry it with
`bash docker/cleanup.sh <that directory>`.

### Typing a task

| Input | What it does |
| --- | --- |
| Enter | Sends the answer. |
| Shift+Enter, Option+Enter or Ctrl-J | Starts a new line in the same answer. |
| Left and Right, Home and End | Move the cursor inside the answer. |
| Ctrl+Up and Ctrl+Down | Move between the lines of the answer. |

When the questions are opened with `multiagents_agent_cli:tasks().`
from a shell started by `./run.sh shell` or `rebar3 shell`, Ctrl-J sends the
answer; use Option+Enter there.

Pasted text with several lines is sent as a separate answer for every line.

### A task without files

Answer `1`, or just press Enter, to the files question. The task is passed to
`multiagents:run/1`, and the agents write everything from scratch:

```text
Task (empty line for Erlang shell)> Write a calculator module with addition and subtraction.
Include files in the request?
  1) No
  2) Enter filenames separated by commas
> 1
[ORCHESTRATOR] Task accepted: Write a calculator module with addition and subtraction.
[1/3 Architect] Analysing the task...
[ARCHITECT DONE] 4027 bytes
[2/3 Coder] Writing code...
[CODER DONE] 8826 bytes
[3/3 Refactor] Reviewing and improving...
[REFACTOR DONE] 11390 bytes
[ORCHESTRATOR] Done. Result saved to _checkout/anthropic/multiagents/result_1797587931.md
[HOT LOAD] module calculator loaded, ready to call

Task (empty line for Erlang shell)>
Erlang shell: generated modules are loaded.
  multiagents_agent_cli:tasks().  asks for more tasks
  q().                            stops the node
Eshell V15.2.7.10 (press Ctrl+G to abort, type help(). for help)
1> calculator:add(2, 3).
5
2> q().
```

The final answer (the reviewed code and the list of changes) is printed
between the `Done` and `HOT LOAD` lines and saved to `_checkout/anthropic/multiagents/`. Press
Enter on an empty task, and the generated `calculator` module is callable in
the Erlang shell that opens, in the same container and on the same node.

### A task with files

![Three-agent pipeline started from ./run.sh with an attached file, terminal demo](assets/shell-multiagents-files.gif)

Answer `2` and enter one or more filenames separated by commas. Spaces around
a name are ignored. Every name is checked first, then the task and the files
are passed to `multiagents:run/2`, which attaches their contents to the
prompt of all three agents:

```text
Task (empty line for Erlang shell)> Add multiplication to the calculator.
Include files in the request?
  1) No
  2) Enter filenames separated by commas
> 2
Filenames> _checkout/anthropic/multiagents/calculator.erl
[ORCHESTRATOR] Task accepted: Add multiplication to the calculator.
[ORCHESTRATOR] Attached file: _checkout/anthropic/multiagents/calculator.erl
[1/3 Architect] Analysing the task...
[ARCHITECT DONE] 3120 bytes
[2/3 Coder] Writing code...
[CODER DONE] 5304 bytes
[3/3 Refactor] Reviewing and improving...
[REFACTOR DONE] 6872 bytes
[ORCHESTRATOR] Done. Result saved to _checkout/anthropic/multiagents/result_1797686008.md
[HOT LOAD] module calculator loaded, ready to call

Task (empty line for Erlang shell)>
Erlang shell: generated modules are loaded.
  multiagents_agent_cli:tasks().  asks for more tasks
  q().                            stops the node
Eshell V15.2.7.10 (press Ctrl+G to abort, type help(). for help)
1> calculator:multiply(2, 3).
6
2> q().
```

The updated module replaces the old `calculator` on the node (it is reloaded),
so the shell already runs the new version with the added function.

Names are relative to the application directory. In Docker only
`_checkout/anthropic/multiagents/` is mounted from the host, so that is where your own files have to be; files
elsewhere on the host do not exist for the container. What the agents do with
the files is described in [Updating existing files](#updating-existing-files).

### Checking the result and continuing

An empty task does not stop anything: it leaves the question loop
and opens an Erlang shell on the same node. Every module the pipeline has
generated so far is already loaded there, so you can call it at once. To give
the agents another task, return to the questions from the shell:

```erlang
1> calculator:add(2, 3).
5
2> multiagents_agent_cli:tasks().

Task (empty line for Erlang shell)> Add multiplication to the calculator.
Include files in the request?
  1) No
  2) Enter filenames separated by commas
> 2
Filenames> _checkout/anthropic/multiagents/calculator.erl
...
[HOT LOAD] module calculator loaded, ready to call

Task (empty line for Erlang shell)>
Erlang shell: generated modules are loaded.
  multiagents_agent_cli:tasks().  asks for more tasks
  q().                            stops the node
ok
3> calculator:multiply(2, 3).
6
4> q().
```

| Command | What it does |
| --- | --- |
| empty task at `Task>` | Leaves the questions and shows the Erlang shell. |
| `multiagents_agent_cli:tasks().` in the shell | Goes back to `Task>`. The node keeps running, so everything loaded so far stays available. |
| `q().` in the shell | Stops the node. In Docker this ends `./run.sh` and starts the cleanup. |

You can alternate between tasks and checks as often as you like. Only `q().`
ends the session: after it the container is gone and the loaded modules with
it, while the sources remain in `_checkout/anthropic/multiagents/` on the host and can be attached
to a later `./run.sh` as files.

### Errors in the question mode

A wrong answer never starts the pipeline: the message is printed and the
question is asked again.

| Message | Cause | What happens next |
| --- | --- | --- |
| `Answer 1 or 2.` | The answer to the files question was something else. | The files question is repeated. |
| `No filenames were given.` | Answer `2`, then an empty line or only commas. | The files question is repeated. |
| `File does not exist: <name>` | The name is not an existing regular file: a typo, a directory, or a host path outside `_checkout/anthropic/multiagents/` in Docker. Printed once for every such name. | Nothing is started, even if the other names are fine. The files question is repeated. |
| `The pipeline was not started: {file_error,<name>,<reason>}` | The file exists but cannot be read, for example `eacces` for missing permissions. | The task question is asked again. |
| `The pipeline was not started: bad_task` | The task is not valid Unicode text. | The task question is asked again. |

Once a run has started, failures are reported by the orchestrator, and the
next task is asked for:

| Message | Cause |
| --- | --- |
| `[ORCHESTRATOR] Failed at step 1/3 Architect: {http_error,<status>,<body>}` | The API answered with an error: `401` for a wrong key, `404` for an unknown model, `429` for rate limits. |
| `[ORCHESTRATOR] Failed at step ...: timeout` | A step took longer than 15 minutes. The agent is killed and restarted. |
| `[ORCHESTRATOR] Failed at step ...: {agent_crashed,<reason>}` | The agent process died during the step. |
| `[HOT LOAD] <path> not loaded: <reason>` | The generated module does not compile, or it has the name of an existing module (`module_already_exists`). The result is still saved. |
| `Orchestrator stopped: <reason>` | The orchestrator itself died; the supervisor restarts it. |

`./run.sh` itself exits with status 2 before starting anything when
`ANTHROPIC_API_KEY` is missing or spans several lines, the model ID contains
a provider prefix or other unexpected characters, there is no terminal, or
Docker is not running. A second run from the same checkout stops with a lock
message.

### From the Erlang shell

Here no questions are asked: the Erlang shell opens at once and you call
`multiagents:run/1,2` yourself. There are two ways to open it, and they
differ in where the requests go:

| Command | Needs | Requests go |
| --- | --- | --- |
| `./run.sh shell` | Docker | Through NGINX and Bifrost, exactly like the question mode. |
| `rebar3 shell` | Erlang/OTP 27+, rebar3 | Directly to the Anthropic API, **bypassing Bifrost**, with your own `ANTHROPIC_API_KEY`. |

```sh
# through Bifrost, in Docker
export ANTHROPIC_API_KEY=sk-ant-...
./run.sh shell

# directly, without Docker and without Bifrost
export ANTHROPIC_API_KEY=sk-ant-...
rebar3 shell
```

Leave the shell with `q().`. The question loop is available locally as well:

```sh
rebar3 compile
ERL_LIBS=_build/default/lib erl -noshell -s multiagents_agent_cli main
```

In the shell, `multiagents:run/1` takes the task alone:

```erlang
1> Task = "Write a calculator module that performs two operations: addition and subtraction.".
"Write a calculator module that performs two operations: addition and subtraction."
2> multiagents:run(Task).
[ORCHESTRATOR] Task accepted: Write a calculator module that performs two operations: addition and subtraction.
[1/3 Architect] Analysing the task...
{ok,#Ref<0.3686017222.1920729089.198412>}
[ARCHITECT DONE] 4027 bytes
[2/3 Coder] Writing code...
[CODER DONE] 8826 bytes
[3/3 Refactor] Reviewing and improving...
[REFACTOR DONE] 11390 bytes
[ORCHESTRATOR] Done. Result saved to _checkout/anthropic/multiagents/result_1797587931.md
[HOT LOAD] module calculator loaded, ready to call
3> calculator:add(2, 3).
5
```

The final answer (the reviewed code and the list of changes) is printed right
after the `Done` line, and the generated module is callable in the same shell
as soon as `[HOT LOAD]` appears. The same result is also sent to the calling process as
`{multiagents, Ref, {ok, Binary}}`, so `flush().` shows it.

To update existing files, pass them as the second argument:
`multiagents:run("Add multiplication to the calculator.", ["_checkout/anthropic/multiagents/calculator.erl"])`.

`run/1` and `run/2` return immediately, so the shell is never blocked. Instead
of `{ok, Ref}` they can return:

| Result | Cause |
| --- | --- |
| `{error, bad_task}` | The task is empty or not valid Unicode text. |
| `{error, {busy, Step}}` | Another run is in progress and is waiting for the agent `Step`. |
| `{error, {file_error, Path, Reason}}` | `run/2` only: a file cannot be read, for example `enoent` when it does not exist or `eisdir` for a directory. Nothing is started. |

## Updating existing files

Without files every run starts from scratch. To change existing code, answer
`2` to the files question and enter the filenames (see
[A task with files](#a-task-with-files)). Their contents are attached to the
prompt of all three agents.

The agents are told to keep everything the task does not ask to change and to
return the complete module, which then replaces `_checkout/anthropic/multiagents/calculator.erl`
and is reloaded. The source files themselves are never modified: the result
always goes to `_checkout/anthropic/multiagents/`.

If a file cannot be read, nothing is started and the error is printed (see
[Errors in the question mode](#errors-in-the-question-mode)).

## Hot code loading

Every ` ```erlang ` block containing `-module(...)` in the final answer is
written to `_checkout/anthropic/multiagents/<module>.erl`, compiled and loaded into the node right
away:

```erlang
[HOT LOAD] module calculator loaded, ready to call
3> calculator:add(2, 3).
5
```

A later run reloads the module with the new version. Existing modules (this
application, OTP) cannot be replaced: the loader refuses with
`module_already_exists`. Compilation errors are printed, and the remaining
modules are still loaded.

**This executes unreviewed LLM code with the node's privileges.**

## Fault tolerance

```erlang
%% Kill an agent mid-step: the orchestrator reports the step and returns to
%% idle, and the supervisor restarts the agent.
3> multiagents:run("Write a stack module."), timer:sleep(500), exit(whereis(multiagents_agent_architect), kill).
[ORCHESTRATOR] Failed at step 1/3 Architect: {agent_crashed,killed}

%% An API error (missing key, 401, 429, timeout) is reported the same way:
[ORCHESTRATOR] Failed at step 1/3 Architect: {http_error,401,#{...}}
```

## Configuration

The API key is read by the SDK from the `ANTHROPIC_API_KEY` environment
variable. Everything else lives in the `env` section of
`src/multiagents.app.src` and applies to all three agents:

| Key | Default | Meaning |
| --- | --- | --- |
| `model` | `<<"claude-opus-5-5">>` | Model ID sent with every request. Must be a binary. |
| `max_tokens` | `8000` | Upper bound on the output tokens of one agent answer. An answer that hits the limit is cut off, so raise it for tasks that produce several large modules. |
| `recv_timeout` | `300000` (5 min) | Milliseconds the SDK waits for the API response of a single request. |
| `cacertfile` | `undefined` | PEM file with the CA that signed the server certificate, for a local gateway. `undefined` uses the system trust store. |

Each value is read on every request, so a change made at runtime takes effect
from the next step, without a restart:

```erlang
application:set_env(multiagents, model, <<"claude-sonnet-5-5">>).
application:set_env(multiagents, max_tokens, 16000).
application:set_env(multiagents, recv_timeout, 600000).
```

To change a default permanently, edit `src/multiagents.app.src` or pass a
`sys.config` to the shell:

```erlang
%% config/sys.config
[{multiagents, [{model, <<"claude-sonnet-5-5">>}, {max_tokens, 16000}]}].
```

```sh
rebar3 shell --config config/sys.config
```

## License

Apache-2.0, see [LICENSE](../../../../LICENSE).
