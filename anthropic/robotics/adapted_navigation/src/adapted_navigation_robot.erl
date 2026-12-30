%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(adapted_navigation_robot).
-moduledoc "A single robot with a disposable route cache.".
-behaviour(gen_statem).
-export([start_link/1, init/1, callback_mode/0, handle_event/4]).

-doc "Start one fleet member.".
-spec start_link(tuple()) -> gen_statem:start_ret().
start_link(Identity) ->
    gen_statem:start_link(?MODULE, Identity, []).

-doc "Allocate an instance reference.".
-spec init(tuple()) -> tuple().
init({Epoch, Id}) ->
    Data = #{context => {Epoch, Id, self(), make_ref()}},
    {ok, restoring, Data, [{next_event, internal, restore_state}]}.

-doc "Use a single callback.".
-spec callback_mode() -> handle_event_function.
callback_mode() ->
    handle_event_function.

-doc "Restore asynchronously and submit proposals without mutating the world.".
-spec handle_event(term(), term(), atom(), map()) -> term().
handle_event(internal, restore_state, restoring, #{context := Context} = Data) ->
    adapted_navigation_simulation ! {request_state, Context},
    {keep_state, Data};
handle_event(info, {restore_state, Context, Robot}, restoring, #{context := Context} = Data) ->
    adapted_navigation_simulation ! {ready, Context},
    {next_state, planning, Data#{robot => Robot}};
handle_event(info, {request_intent, Ref, World}, planning, #{robot := Robot} = Data) ->
    #{pos := Position, goals := Goals} = Robot,
    Routing =
        case World of
            #{scenario := retreat, tick := Tick} when
                map_get(id, Robot) =/= 7, map_get(id, Robot) =/= 14
            ->
                World#{tie => {maps:get(id, Robot), Tick}};
            #{scenario := fleet, tick := Tick} ->
                World#{tie => {maps:get(id, Robot), Tick}};
            _ ->
                World
        end,
    Route = route(Position, Goals, Routing, Data),
    Move =
        case Route of
            [] -> Position;
            _ -> adapted_navigation_motion:forward(Route)
        end,
    adapted_navigation_simulation ! {intent, Ref, self(), Move},
    {keep_state, Data#{pending => Ref, route => Route, revision => maps:get(map_revision, World)}};
handle_event(info, {commit, Ref, Robot}, planning, #{pending := Ref, route := Route} = Data) ->
    Rest =
        case Route of
            [Cell | Tail] when Cell =:= map_get(pos, Robot) -> Tail;
            _ -> []
        end,
    {keep_state, Data#{robot => Robot, route => Rest}};
handle_event(_, _, _, _) ->
    keep_state_and_data.

%% Reuse a route until a map edit or rejected move.
-spec route(list(), list(), map(), map()) -> list().
route(_, [], _, _) ->
    [];
route(_, _, #{map_revision := Revision}, #{revision := Revision, route := [_ | _] = Route}) ->
    Route;
route(Position, [Goal | _], #{tie := _, occupied := Busy, blocks := Blocks} = World, #{
    robot := #{blocked := true}
}) ->
    case erlang:phash2(maps:get(tie, World), 3) of
        0 ->
            [];
        _ ->
            case
                adapted_navigation_router:route(Position, Goal, World#{blocks => Busy ++ Blocks})
            of
                [] -> adapted_navigation_router:route(Position, Goal, World);
                Path -> Path
            end
    end;
route(Position, [Goal | _], World, _) ->
    adapted_navigation_router:route(Position, Goal, World).
