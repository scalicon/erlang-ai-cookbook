%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(adapted_navigation_robot_sup).
-moduledoc "Dynamic fleet supervisor.".
-behaviour(supervisor).
-export([start_link/0, init/1, replace/2, members/0]).

-doc "Start the dynamic supervisor.".
-spec start_link() -> supervisor:startlink_ret().
start_link() ->
    supervisor:start_link({local, ?MODULE}, ?MODULE, []).

-doc "Set fleet restart tolerance.".
-spec init([]) -> {ok, {map(), []}}.
init([]) ->
    {ok, {#{strategy => one_for_one, intensity => 20, period => 10}, []}}.

-doc "Index current child instances.".
-spec members() -> map().
members() ->
    #{Id => Pid || {Id, Pid, _, _} <- supervisor:which_children(?MODULE)}.

-doc "Recreate processes for a new world.".
-spec replace(integer(), [integer()]) -> ok.
replace(Epoch, Ids) ->
    lists:foreach(
        fun(Id) ->
            ok = supervisor:terminate_child(?MODULE, Id),
            ok = supervisor:delete_child(?MODULE, Id)
        end,
        maps:keys(members())
    ),
    lists:foreach(
        fun(Id) ->
            {ok, _} = supervisor:start_child(?MODULE, #{
                id => Id,
                restart => permanent,
                start => {adapted_navigation_robot, start_link, [{Epoch, Id}]}
            })
        end,
        Ids
    ).
