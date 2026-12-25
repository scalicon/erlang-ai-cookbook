%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(multiagents_agent_worker).

-moduledoc """
Shared `gen_server` for all three agents.

The process is registered under the agent module name (`multiagents_agent_architect`,
`multiagents_agent_coder` or `multiagents_agent_refactor`); the module itself only defines the role
through the `system/0` and `prompt/1` callbacks.
""".

-behaviour(gen_server).

-export([start_link/1]).
-export([init/1, handle_call/3, handle_cast/2]).

-export_type([agent/0, ctx/0]).

-type agent() :: multiagents_agent_architect | multiagents_agent_coder | multiagents_agent_refactor.
-type ctx() :: #{task := binary(), plan => binary(), code => binary()}.

-doc "Returns the system prompt that defines the agent's role.".
-callback system() -> binary().

-doc "Builds the user message from the pipeline context.".
-callback prompt(Ctx :: ctx()) -> iodata().

-doc "Starts an agent process registered under the name `Agent`.".
-spec start_link(Agent :: agent()) -> gen_server:start_ret().
start_link(Agent) ->
    gen_server:start_link({local, Agent}, ?MODULE, Agent, []).

-doc "Keeps the agent module name as the server state.".
-spec init(Agent :: agent()) -> {ok, agent()}.
init(Agent) ->
    {ok, Agent}.

-doc "Agents accept work through casts only; every call is rejected.".
-spec handle_call(Request :: term(), From :: gen_server:from(), Agent :: agent()) ->
    {reply, {error, unsupported}, agent()}.
handle_call(_, _, Agent) ->
    {reply, {error, unsupported}, Agent}.

-doc """
Runs one LLM request and sends `{agent_result, Ref, Result}` back to `From`.

The API call blocks only the agent process; the orchestrator and the shell
stay free.
""".
-spec handle_cast(
    Request :: {run, From :: pid(), Ref :: reference(), Ctx :: ctx()}, Agent :: agent()
) -> {noreply, agent()}.
handle_cast({run, From, Ref, Ctx}, Agent) ->
    Result = multiagents_llm_client:chat(Agent:system(), Agent:prompt(Ctx)),
    From ! {agent_result, Ref, Result},
    {noreply, Agent}.
