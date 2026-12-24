%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(shell_multiagents_app).

-moduledoc "Application callback module: starts the top-level supervisor.".

-behaviour(application).

-export([start/2, stop/1]).

-doc "Starts the supervision tree.".
-spec start(StartType :: application:start_type(), StartArgs :: term()) ->
    supervisor:startlink_ret().
start(_, _) ->
    shell_multiagents_sup:start_link().

-doc "Called after the application has stopped; nothing to clean up.".
-spec stop(State :: term()) -> ok.
stop(_) ->
    ok.
