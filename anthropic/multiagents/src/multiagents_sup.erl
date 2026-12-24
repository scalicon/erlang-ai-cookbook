%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(multiagents_sup).

-moduledoc "Top-level `one_for_one` supervisor of the three agents and the orchestrator.".

-behaviour(supervisor).

-export([start_link/0, init/1]).

-doc "Starts the supervisor registered as `multiagents_sup`.".
-spec start_link() -> supervisor:startlink_ret().
start_link() ->
    supervisor:start_link({local, ?MODULE}, ?MODULE, []).

-doc "Returns the child specifications: one worker per agent plus the orchestrator.".
-spec init(Args :: []) -> {ok, {supervisor:sup_flags(), [supervisor:child_spec()]}}.
init([]) ->
    Agents = [
        #{id => Agent, start => {multiagents_agent_worker, start_link, [Agent]}}
     || Agent <- [
            multiagents_agent_architect, multiagents_agent_coder, multiagents_agent_refactor
        ]
    ],
    Orchestrator = #{
        id => multiagents_agent_orchestrator,
        start => {multiagents_agent_orchestrator, start_link, []}
    },
    {ok, {#{strategy => one_for_one}, Agents ++ [Orchestrator]}}.
