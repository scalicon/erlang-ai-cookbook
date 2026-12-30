%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(adapted_navigation_sup).
-moduledoc "Supervise the controller, fleet, loader and three roles.".
-behaviour(supervisor).
-export([start_link/0, init/1]).

-doc "Start the root.".
-spec start_link() -> supervisor:startlink_ret().
start_link() ->
    supervisor:start_link({local, ?MODULE}, ?MODULE, []).

-doc "Build six independent child specs.".
-spec init([]) -> {ok, {map(), [map()]}}.
init([]) ->
    Roles = [adapted_navigation_coordinator, adapted_navigation_coder, adapted_navigation_reviewer],
    Agents = [
        #{id => Role, start => {adapted_navigation_agent, start_link, [Role]}}
     || Role <- Roles
    ],
    Children = [
        #{
            id => adapted_navigation_robot_sup,
            type => supervisor,
            shutdown => infinity,
            start => {adapted_navigation_robot_sup, start_link, []}
        },
        #{
            id => adapted_navigation_code_manager,
            start => {adapted_navigation_code_manager, start_link, []}
        },
        #{
            id => adapted_navigation_simulation,
            start => {adapted_navigation_simulation, start_link, []}
        }
    ],
    {ok, {#{strategy => one_for_one}, Children ++ Agents}}.
