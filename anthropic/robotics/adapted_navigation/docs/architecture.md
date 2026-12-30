# Architecture

## Module overview

Start with the [simulation](../src/adapted_navigation_simulation.erl) to follow a robot through one tick, or the [agent workflow](../src/adapted_navigation_agent.erl) to see what happens when the robots need help.

| Module | Responsibility |
|---|---|
| [`adapted_navigation_app`](../src/adapted_navigation_app.erl) | Starts the OTP application and Cowboy HTTP listener. |
| [`adapted_navigation_sup`](../src/adapted_navigation_sup.erl) | Supervises the simulation, fleet supervisor, code manager and three agent processes. |
| [`adapted_navigation_robot_sup`](../src/adapted_navigation_robot_sup.erl) | Starts and restarts individual robots. |
| [`adapted_navigation_ws_handler`](../src/adapted_navigation_ws_handler.erl) | Handles browser commands and sends snapshots and source updates over WebSocket. |
| [`adapted_navigation_simulation`](../src/adapted_navigation_simulation.erl) | Owns the current world, collects proposed moves and commits each tick. |
| [`adapted_navigation_world`](../src/adapted_navigation_world.erl) | Defines warehouse geometry and assigns delivery jobs. |
| [`adapted_navigation_robot`](../src/adapted_navigation_robot.erl) | Keeps one robot’s route and proposes its next move. |
| [`adapted_navigation_router`](../src/adapted_navigation_router.erl) | Uses breadth-first search to find a route to a destination. |
| [`adapted_navigation_conflict`](../src/adapted_navigation_conflict.erl) | Groups competing moves, checks reservations and tests whether a pair can reach its goals. |
| [`adapted_navigation_motion`](../src/adapted_navigation_motion.erl) | Supplies the original movement functions. An approved update adds `resolve_conflict/3` at runtime. |
| [`adapted_navigation_code_manager`](../src/adapted_navigation_code_manager.erl) | Tracks request limits, serves recorded turns and loads approved modules. |
| [`adapted_navigation_agent`](../src/adapted_navigation_agent.erl) | Runs the Coordinator, Coder and Reviewer roles and sequences their work. |
| [`adapted_navigation_agent_tools`](../src/adapted_navigation_agent_tools.erl) | Defines the tools each role can use and checks the returned arguments. |
| [`adapted_navigation_anthropic`](../src/adapted_navigation_anthropic.erl) | Calls the Anthropic Erlang SDK and streams the Coder’s draft. |
| [`adapted_navigation_validator`](../src/adapted_navigation_validator.erl) | Checks and compiles candidate code and tests its behavior in a temporary Erlang VM. |

The [Replay adapter](../test/support/adapted_navigation_replay.erl) lives under `test/support/`. It checks the recording and returns the next tool call for the expected role and phase.

## Module interaction

Follow the arrows from the browser to the simulation. Most ticks stay on the movement branches. When the current policy cannot resolve an incident, the simulation asks the code manager to start a workflow. Each arrow shows who initiates a call or sends a message. Return values are omitted.

```mermaid
flowchart TD
    UI[Browser] -->|commands| WS[ws_handler]
    WS -->|controls and snapshots| S[simulation]
    WS -->|source| M[code_manager]
    S -->|request_intent| R[robot]
    R -->|intent| S
    R --> P[router]
    S -->|reservations| C[conflict]
    S -->|incident| M
    M -->|start Coordinator| A[agent]
    A -->|Live| L[anthropic]
    A -->|check candidate| V[validator]
    A -->|turns and verdicts| M
    M -->|Replay| T[Replay adapter]
    M -->|hot load| F[motion]
    R -->|next step| F
```

Coordinator, Coder and Reviewer are three processes running the same `agent` module. The [supervision tree](#supervision) shows which supervisor owns each process. The [review sequence](#messages-and-review) shows how a candidate moves between roles.

## Code navigation

- **Why did a robot wait?** Find `request_intent` in [robot](../src/adapted_navigation_robot.erl). Follow the proposal into [simulation](../src/adapted_navigation_simulation.erl), then inspect `groups/2` and `reserve/2` in [conflict](../src/adapted_navigation_conflict.erl).
- **What did Claude receive?** Start at `turn/5` in [agent](../src/adapted_navigation_agent.erl). Compare the [role prompts](../priv/prompts/) with the tools in [agent_tools](../src/adapted_navigation_agent_tools.erl).
- **How does the browser show unfinished code?** Compare `read_stream/2` in [anthropic](../src/adapted_navigation_anthropic.erl) with `replay_preview/2` in [agent](../src/adapted_navigation_agent.erl). Both send previews to the code manager.
- **When does new code take effect?** Follow `draft/4` in [agent](../src/adapted_navigation_agent.erl) through `validate/2` in [validator](../src/adapted_navigation_validator.erl). After approval, `load_version/3` in [code_manager](../src/adapted_navigation_code_manager.erl) calls `code:load_binary/3` in the running simulator.

## Supervision

Every project module has the prefix `adapted_navigation_`. The two supervisors use one_for_one. Cowboy owns its listener separately.

```mermaid
flowchart TD
    Root[sup] --> Simulation[simulation]
    Root --> Fleet[robot_sup]
    Root --> Manager[code_manager]
    Root --> Coordinator[agent Coordinator]
    Root --> Coder[agent Coder]
    Root --> Reviewer[agent Reviewer]
    Fleet --> Robots[One gen_statem per robot]
```

The simulation owns confirmed jobs, cells and map revisions. Each robot can rebuild its own route from that state. The fleet supervisor allows 20 restarts in 10 seconds. A new robot requests its confirmed state using an epoch, ID, PID and fresh reference. The simulation checks the supervisor's current child before restoring it. If the simulation restarts, it starts a new epoch. State lives in memory. The diagram below follows one robot from recovery to normal movement.

```mermaid
stateDiagram-v2
    [*] --> restoring
    restoring --> planning: matching restore_state
    planning --> planning: request_intent and commit
    planning --> [*]: process exits
```

## Tick protocol

One step permits waiting or an orthogonal move. The 375 ms simulation clock is independent of browser rendering. A missing intent after 100 ms leaves the starting cell occupied. The simulation checks all proposals before committing any move. Entering another robot's starting cell is forbidden. A reserved plan is limited to 24 frames.

```mermaid
sequenceDiagram
    participant S as Simulation
    participant R as Robots
    participant P as Policy worker
    S->>R: request_intent with tick reference
    R-->>S: intent
    S->>S: Check occupancy and targets
    S->>R: commit actual positions
    opt Conflict with installed policy
        S->>P: Participants and snapshot
        P-->>S: Validated frames or hold
    end
```

The route planner uses breadth-first search (BFS). A separate joint search measures reachability and shortest distance for the corridor tests. It returns no route. The missing maneuver belongs to the Claude-authored motion module.

## Messages and review

The Coordinator describes the incident, the Coder proposes Erlang code and the Reviewer decides whether to approve the file that passed local checks. Each has a separate prompt in `priv/prompts/`. Coder and Reviewer also share `motion.md` and the validator’s list of allowed operations. Self-heal adds `repair.md`.

The Live adapter uses [SDK 0.1.0](../README.md#configuration). For Coordinator and Reviewer, the Messages call reduces to this excerpt with an open client and prepared parameters.

```erlang
Body = Params#{model => Model, max_tokens => Tokens},
anthropic_client_messages:create(Client, Body).
```

Coder uses `anthropic_client_messages:stream/2` so the browser can preview the draft. The adapter closes the client after each request. It sets `max_retries` to zero and caps the timeout at the time left for the incident. Replay reads recorded tools in order and checks the expected role and phase.

| Role | Allowed tools | Maximum output tokens | Request timeout |
|---|---|---:|---:|
| Coordinator | request_implementation, notify_operator, escalate | 1024 | 45 s |
| Coder | submit_candidate | 16384 | 120 s |
| Reviewer | request_changes, approve_candidate | 4096 | 60 s |

An incident can use up to five requests in 480 seconds, including at most three Coder submissions. The session limit is 20 requests. A first-pass approval takes three. If the Reviewer requests changes on the first submission and two requests remain, the Coder can revise once and the Reviewer can check the revision.

The diagram follows the handoffs. The workflow routes results between roles. Only a defect in the candidate can send code back for revision. A transport or validation infrastructure failure stops the workflow.

```mermaid
sequenceDiagram
    participant C as Coordinator
    participant D as Coder
    participant V as Validation VM
    participant R as Reviewer
    C->>D: Incident and editable blocks
    D->>C: New functions or block replacements
    C->>V: Assembled module
    alt Candidate fails local checks
        V-->>D: Latest defect only, within submission limit
    else Infrastructure failure
        V-->>C: Stop
    else Checks pass
        V-->>R: Candidate and checks
        alt First submission needs changes and two sends remain
            R-->>D: Concrete defect
            D->>V: One correction
            V-->>R: Only if validation passes
        end
        R-->>C: Exact approved ID or rejection
    end
```

## Motion contract

Live keeps the module header and both route primitives locally. The first Learn request asks for the resolver and helpers. Subsequent drafts number the latest body paragraphs from 1, separated by blank lines. A line such as `%% replace 2-3` introduces code replacing that inclusive range. Multiple edits refer to the same input and must be ordered and disjoint. Unmentioned paragraphs remain in place. Invalid ranges stop the workflow before compilation. The 16 KiB limit applies to the assembled file as well as the tool argument.

Reviewer receives the assembled module and one-based changed line ranges for the latest edit. The approval ID hashes the full file. Replay applies the recorded body and edits through the same assembly path as Live.

Positions are [x,y] integer lists measured in cells. The baseline takes the head of a nonempty route or newest-first history. The additional resolve_conflict/3 receives sorted IDs, a map containing geometry and robot jobs, and limits. It can return hold, an escalation, or a map of equally long paths wrapped in a plan tuple. The controller checks each frame and validates the next frame again at commit.

### Validation and activation

1. **Check the source.** A temporary Erlang VM parses the abstract syntax tree without rewriting it. The validator’s `contract/0` lists allowed expressions, operators and calls. The two route primitives must still return the list head directly. OTP handles duplicate definitions and compiler diagnostics.
2. **Check the compiled module.** The worker inspects BEAM imports and exports with `beam_lib` and runs the candidate under time and heap limits. Learn checks passing in both directions. Self-heal adds a blocked side at (6, 2), a parked robot that must give way, mirrored layouts and a sealed passage. A safe hold is acceptable when a third robot occupies (5, 4).
3. **Review the result.** Only a candidate that passes local checks reaches the Reviewer. A revision uses the latest source, incident, contract and specific feedback. The approval must identify the exact assembled bytes.
4. **Load at a tick boundary.** The code manager checks the source and BEAM digests, approval, deadline and available atom space. The simulator checks the loaded module before resuming. Robot processes keep their PIDs. If the old code is busy, never force a purge.

The temporary VM receives no SDK key. The main VM can read the Live environment. See the [safety warning](../README.md) and [recovery limits](operations.md#qualification-limits).

### Source previews

The Coordinator monitors a separate workflow process. During Self-heal, the affected pair can wait while other robots continue. The resolver sees participating robots and treats other occupied cells as blocked. The simulation checks reservations against the whole fleet.

During generation, the manager checks the caller PID and workflow token before forwarding draft updates. Only the completed response can enter validation. It must contain one allowed tool call. Coder supplies only `source`. Reasoning blocks are ignored and excluded from recordings. Extra text, unknown blocks, unexpected fields, multiple calls and truncated responses fail the check.

A new attempt clears the preview. If the workflow stops, the browser shows the installed source again. See [the console guide](scenarios.md#inspecting-the-running-module) for the difference between a submission and the assembled file.
