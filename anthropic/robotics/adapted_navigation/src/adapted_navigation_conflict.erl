%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(adapted_navigation_conflict).
-moduledoc "Atomic cell reservation checks.".
-export([reserve/2, reachability/3, plan/3, groups/2, snapshot/2, propose/3, target/2]).

-doc "Hold competing intents and propagate occupied cells.".
-spec reserve(map(), map()) -> map().
reserve(#{robots := Robots} = World, Moves) ->
    Positions = maps:map(fun(_, Robot) -> maps:get(pos, Robot) end, Robots),
    Valid = maps:map(
        fun(Id, Position) ->
            Target = maps:get(Id, Moves, Position),
            case
                adapted_navigation_world:free(Target, World) andalso
                    adapted_navigation_world:distance(Position, Target) =< 1
            of
                true -> Target;
                false -> Position
            end
        end,
        Positions
    ),
    %% No move may enter a starting cell, even when the occupant moves away.
    %% Consequently a rejected intent cannot invalidate any remaining move.
    Occupied = maps:from_keys(maps:values(Positions), true),
    Claims = maps:groups_from_list(fun(Id) -> maps:get(Id, Valid) end, maps:keys(Valid)),
    maps:map(
        fun(Id, Target) ->
            case {maps:is_key(Target, Occupied), maps:get(Target, Claims)} of
                {false, [Id]} -> Target;
                _ -> maps:get(Id, Positions)
            end
        end,
        Valid
    ).

-doc "Measure joint reachability without constructing or returning a route.".
-spec reachability(tuple(), tuple(), map()) -> {reachable | unreachable, non_neg_integer()}.
reachability(Start, Goal, World) ->
    explore(queue:from_list([{Start, 0}]), #{Start => true}, Goal, World).

%% Count distinct ordered configurations in the connected component.
-spec explore(queue:queue(), map(), tuple(), map()) -> {atom(), non_neg_integer()}.
explore(Queue, Seen, Goal, World) ->
    case queue:out(Queue) of
        {empty, _} ->
            {unreachable, map_size(Seen)};
        {{value, {Goal, Depth}}, _} ->
            {reachable, Depth};
        {{value, {{First, Second}, Depth}}, Rest} ->
            Options = [
                {Left, Right}
             || Left <- [First | adapted_navigation_world:neighbors(First, World)],
                Right <- [Second | adapted_navigation_world:neighbors(Second, World)],
                Left =/= Right,
                Left =/= Second,
                Right =/= First,
                not is_map_key({Left, Right}, Seen)
            ],
            New = queue:from_list([{Pair, Depth + 1} || Pair <- Options]),
            explore(
                queue:join(Rest, New), maps:merge(Seen, maps:from_keys(Options, true)), Goal, World
            )
    end.

-doc "Validate synchronized plans against every reserved cell.".
-spec plan(map(), [integer()], term()) -> {ok, [map()]} | rejected.
plan(World, Participants, {plan, Steps}) when is_map(Steps) ->
    try
        true = lists:sort(Participants) =:= lists:sort(maps:keys(Steps)),
        [Length] = lists:usort([length(Path) || Path <- maps:values(Steps)]),
        true = Length >= 1 andalso Length =< 24,
        ok = check_return(World, Steps),
        {ok, frames(World, Steps, Length)}
    catch
        error:_ -> rejected
    end;
plan(_, _, _) ->
    rejected.

-doc "A parked participant must return to its station after yielding.".
-spec target(list(), list()) -> list().
target(Station, []) -> Station;
target(_, [Goal | _]) -> Goal.

%% A joint plan involving a parked robot must release the route and restore the station.
-spec check_return(map(), map()) -> ok.
check_return(#{scenario := retreat, robots := Robots}, Steps) ->
    Pair = maps:with(maps:keys(Steps), Robots),
    case lists:any(fun(#{goals := Goals}) -> Goals =:= [] end, maps:values(Pair)) of
        true ->
            maps:foreach(
                fun(Id, #{pos := Pos, goals := Goals}) ->
                    Target = target(Pos, Goals),
                    Target = lists:last(maps:get(Id, Steps))
                end,
                Pair
            );
        false ->
            ok
    end;
check_return(_, _) ->
    ok.

%% Validate successive world states without moving live processes.
-spec frames(map(), map(), non_neg_integer()) -> [map()].
frames(_, _, 0) ->
    [];
frames(#{robots := Robots} = World, Steps, Remaining) ->
    Moves = maps:map(fun(_, Path) -> hd(Path) end, Steps),
    Approved = reserve(World, Moves),
    Moves = maps:with(maps:keys(Moves), Approved),
    Next = maps:map(fun(Id, Robot) -> Robot#{pos => maps:get(Id, Approved)} end, Robots),
    Rest = maps:map(fun(_, Path) -> tl(Path) end, Steps),
    [Moves | frames(World#{robots => Next}, Rest, Remaining - 1)].

-doc "Partition intent dependencies into disjoint connected components.".
-spec groups(map(), map()) -> [[integer()]].
groups(#{robots := Robots}, Moves) ->
    Ids = lists:sort(maps:keys(Robots)),
    Edges = [
        {First, Second}
     || First <- Ids,
        Second <- Ids,
        First < Second,
        intersects(maps:get(First, Robots), maps:get(Second, Robots), Moves)
    ],
    lists:sort(lists:foldl(fun merge_group/2, [], Edges)).

%% Include dependencies on stationary owners and shared destinations.
-spec intersects(map(), map(), map()) -> boolean().
intersects(#{id := First, pos := Left}, #{id := Second, pos := Right}, Moves) ->
    FirstTarget = maps:get(First, Moves, Left),
    SecondTarget = maps:get(Second, Moves, Right),
    FirstTarget =:= SecondTarget orelse FirstTarget =:= Right orelse SecondTarget =:= Left.

%% Unite all components incident to the new edge.
-spec merge_group(tuple(), list()) -> list().
merge_group({Left, Right}, Groups) ->
    {Touched, Others} = lists:partition(
        fun(Group) ->
            lists:member(Left, Group) orelse lists:member(Right, Group)
        end,
        Groups
    ),
    [lists:usort([Left, Right | lists:append(Touched)]) | Others].

-doc "Use the same participant view for the model and the runtime resolver.".
-spec snapshot([integer()], map()) -> map().
snapshot(Ids, #{robots := Robots, blocks := Blocks} = World) ->
    Others = [Pos || #{pos := Pos} <- maps:values(maps:without(Ids, Robots))],
    Participants = maps:map(
        fun(_, Robot) -> maps:with([id, pos, goals], Robot) end,
        maps:with(Ids, Robots)
    ),
    (maps:with([width, height, walls], World))#{robots => Participants, blocks => Others ++ Blocks}.

-doc "Resolve the optional motion export in the current VM at call time.".
-spec propose(list(), map(), map()) -> term().
propose(Ids, Snapshot, Limits) ->
    case code:ensure_loaded(adapted_navigation_motion) of
        {module, Module} ->
            case erlang:function_exported(Module, resolve_conflict, 3) of
                true -> Module:resolve_conflict(Ids, snapshot(Ids, Snapshot), Limits);
                false -> {escalate, capability_missing}
            end;
        _ ->
            {escalate, module_unavailable}
    end.
