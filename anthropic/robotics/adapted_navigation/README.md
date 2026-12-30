# Erlang AI Cookbook · Robotics · Adapted Navigation

![Terminal walkthrough of cloning the cookbook, starting Live and following the first Coder attempts](priv/www/assets/adapted-navigation.gif)

> [!WARNING]
> **Simulation only. Do not use this approach in production or to control physical robots.**
>
> In Live mode, Claude writes Erlang code. Replay uses prepared source files. Both paths test the candidate in a temporary Erlang VM inside the same container. After approval the simulator loads it into the **same BEAM VM as the robots**. The temporary VM is not a security sandbox. A faulty or malicious module could stop every robot, corrupt the simulation or expose credentials accessible to the application. Static checks, review and tests cannot guarantee safety. Use only synthetic data in a disposable test environment. Keep production credentials and systems out of reach.
>
> For a production design, consider a purpose-built domain-specific language (DSL) that limits what the model can express. A narrower set of actions can make decisions easier to validate, audit and reproduce. The trade-off is less flexibility. New behaviors may require engineering work to extend and maintain the language. A DSL alone cannot establish safety.

## Quick Start

What happens when two robots try to enter the same cell? In this demo they stop, Claude writes a way for them to pass, and Erlang loads the new code while the robots keep their process IDs. The simulator plans routes and checks every move locally.

Start with **Replay**. It uses recorded Claude responses and needs no API key. You need Docker Compose v2, a browser and, for the short commands, Make. The first build downloads dependencies.

From the repository root, run

```sh
cd anthropic/robotics/adapted_navigation
make replay
```

Open [the warehouse](http://127.0.0.1:8080/) and click **Run Demo**. Keep **Agent Console** open for the first incident.

1. **Learn** — At tick 4 both robots want cell (5, 3). Watch **Active Source** as the simulator prepares v2. After approval, the robots pass each other and return home.
2. **Scale** — Twenty robots use v2 to complete 34 deliveries without calling Claude.
3. **Self-heal** — Two robots meet in a narrow corridor. In the included recording, v2 needs help and the simulator loads v3. In Live, v2 may already know how to pass.

Choose **Run** to try [one scenario at a time](docs/scenarios.md#controls). Stop and remove the container with `make down`. [Copy any Live records](docs/operations.md#data-and-verification) before removing or replacing a container.

## Available Commands

Run these from `anthropic/robotics/adapted_navigation/`.

| Command | What it does |
|---|---|
| `make` or `make help` | Print a pointer to this guide. |
| `make build` | Build the runtime image. |
| `make replay` | Start the demo with [recorded responses](docs/operations.md#replay-provenance). |
| `make live` | Start a session that can make paid requests automatically. |
| `make logs` | Follow [server logs](docs/operations.md#console-logs). Ctrl+C stops following them. |
| `make shell` | Open a shell in the running container. |
| `make down` | Stop and remove the navigation container. |
| `make test` | Run EUnit and Common Test. |
| `make check` | Also check dependencies, cross-references, diagrams and browser behavior. |
| `make clean` or `make clean-all` | Remove the container and both navigation images. Host exports and Docker build cache remain. |

## Configuration

The service binds to `127.0.0.1`. Set `ADAPTED_NAVIGATION_PORT` to change port `8080`. To keep two sessions, give the second one a different port and a distinct `COMPOSE_PROJECT_NAME`. The default project is `scalicon-erlang-ai-cookbook`.

The Docker build uses Erlang/OTP 29.2.1 and Scalicon’s [Anthropic Erlang SDK](https://github.com/scalicon/anthropic-sdk-erlang) 0.1.0.

Explore the [Erlang modules and their interactions](docs/architecture.md#module-overview), follow a [robot’s move through the code](docs/architecture.md#code-navigation) or see [how the simulator checks generated code](docs/architecture.md#motion-contract).

### Live

**Starting Live authorizes paid requests for this session.** Learn and Self-heal can trigger them without another prompt. Check your workspace spending limit in Anthropic Console first. See [request limits by role](docs/architecture.md#messages-and-review).

Export `ANTHROPIC_API_KEY` from your secret manager, then run `make live`. The default model for all three roles is `claude-sonnet-5-6`. Set `ANTHROPIC_MODEL` before launch to use another available model.

Only `make live` forwards the key. Docker administrators can read the container environment. Keep environment dumps and resolved Compose configurations out of logs and bug reports.

### Without Make

These commands mirror the Makefile and have not been tested independently. To start Replay, run the following command from the demo directory.

```sh
env -u ANTHROPIC_API_KEY MODE=replay INTERNAL=false \
    docker compose -f docker/compose.yaml up --build -d --wait anthropic-adapted-navigation
```

For Live only, with the key already exported, run

```sh
printf '%s\n' 'services:' '  anthropic-adapted-navigation:' '    environment:' '      - ANTHROPIC_API_KEY' |
    MODE=live INTERNAL=false docker compose -f docker/compose.yaml -f - up --build -d --wait anthropic-adapted-navigation
```

For other tasks, define these shortcuts once in the same shell. Run only the command you need.

```sh
compose() { docker compose -f docker/compose.yaml "$@"; }
service=anthropic-adapted-navigation
navigation_tests() {
    env -u ANTHROPIC_API_KEY NAV_TARGET=tests RUN_KIND=test MODE=replay INTERNAL=true \
        docker compose -f docker/compose.yaml \
        -p "${COMPOSE_PROJECT_NAME:-scalicon-erlang-ai-cookbook}-navigation-tests" \
        run --build --rm --no-deps -T "$service" sh "$1"
}
```

- Build with `compose build "$service"`.
- Follow logs with `compose logs -f "$service"` or open a shell with `compose exec "$service" sh`.
- Run `navigation_tests start.sh` for tests or `navigation_tests check.sh` for all checks.
- Stop and remove the container with `compose rm -sfv "$service"`. To also remove the images, run `docker image rm "scalicon/$service:runtime" "scalicon/$service:tests"`. Docker reports any missing tags.
