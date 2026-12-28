%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(pid_to_pid_sup).

-moduledoc """
Top-level supervisor of the processes `alpha` and `beta`.

The strategy is `one_for_all`: a dialogue cannot go on without one of its sides,
so both processes restart together, with empty histories.
""".

-behaviour(supervisor).

-export([start_link/0, init/1]).

-doc "Starts the supervisor registered as `pid_to_pid_sup`.".
-spec start_link() -> supervisor:startlink_ret().
start_link() ->
    supervisor:start_link({local, ?MODULE}, ?MODULE, []).

-doc "Returns the child specifications of `alpha` and `beta`.".
-spec init(Args :: []) -> {ok, {supervisor:sup_flags(), [supervisor:child_spec()]}}.
init([]) ->
    Chats = [
        #{id => Name, start => {pid_to_pid_chat, start_link, [Name]}}
     || Name <- [alpha, beta]
    ],
    {ok, {#{strategy => one_for_all}, Chats}}.
