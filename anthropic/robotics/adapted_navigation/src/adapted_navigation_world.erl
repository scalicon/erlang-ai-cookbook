%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(adapted_navigation_world).
-moduledoc "Warehouse geometry and synthetic jobs.".
-export([load/1, free/2, neighbors/2, distance/2]).

-doc "Read a packaged scenario.".
-spec load(open_aisle | fleet | retreat | retreat_stress | mirrored) -> map().
load(mirrored) ->
    mirrored();
load(Name) ->
    Path = filename:join([
        code:priv_dir(adapted_navigation), "scenarios", atom_to_list(Name) ++ ".json"
    ]),
    {ok, Bytes} = file:read_file(Path),
    Data = json:decode(Bytes),
    #{
        <<"width">> := Width,
        <<"height">> := Height,
        <<"robots">> := Jobs,
        <<"blocked_rectangles_xywh">> := Rectangles
    } = Data,
    Walls = [
        [X, Y]
     || [Left, Top, Columns, Rows] <- Rectangles,
        X <- lists:seq(Left, Left + Columns - 1),
        Y <- lists:seq(Top, Top + Rows - 1)
    ],
    Robots =
        #{
            Id => #{
                id => Id,
                pos => Start,
                goals => Goals,
                task => 1,
                repeat => maps:get(<<"repeat">>, Job, false),
                blocked => false
            }
         || #{<<"id">> := Id, <<"start">> := Start, <<"goals">> := Goals} = Job <- Jobs
        },
    #{
        scenario => Name,
        width => Width,
        height => Height,
        walls => Walls,
        blocks => maps:get(<<"inject_before_first_intent">>, Data, []),
        robots => Robots
    }.

-doc "Check the static floor and user obstacles.".
-spec free(list(), map()) -> boolean().
free([X, Y] = Cell, World) when is_integer(X), is_integer(Y) ->
    X >= 0 andalso Y >= 0 andalso X < maps:get(width, World) andalso
        Y < maps:get(height, World) andalso not lists:member(Cell, maps:get(walls, World)) andalso
        not lists:member(Cell, maps:get(blocks, World));
free(_, _) ->
    false.

-doc "Enumerate orthogonal steps.".
-spec neighbors(list(), map()) -> [list()].
neighbors([X, Y], World) ->
    [Cell || Cell <- [[X + 1, Y], [X - 1, Y], [X, Y + 1], [X, Y - 1]], free(Cell, World)].

-doc "Return Manhattan distance.".
-spec distance(list(), list()) -> non_neg_integer().
distance([X, Y], [OtherX, OtherY]) ->
    abs(X - OtherX) + abs(Y - OtherY).

%% Build two independent corridors with a reflected second pocket.
-spec mirrored() -> map().
mirrored() ->
    Base = load(retreat),
    Walls = maps:get(walls, Base),
    Second = [[reflect(X), Y + 4] || [X, Y] <- Walls],
    Background = lists:seq(1, 20) -- [3, 7, 14, 17],
    Robots = maps:get(robots, Base),
    Shift = fun([X, Y]) -> [X, Y + 4] end,
    Free = maps:map(
        fun(_, #{pos := Pos, goals := Goals} = Robot) ->
            Robot#{pos => Shift(Pos), goals => lists:map(Shift, Goals)}
        end,
        maps:with(Background, Robots)
    ),
    Pairs = (maps:with([7, 14], Robots))#{
        3 => (maps:get(3, Robots))#{pos => [7, 5], goals => [[2, 5]], repeat => false},
        17 => (maps:get(17, Robots))#{pos => [5, 5], goals => [[10, 5]], repeat => false}
    },
    Base#{
        scenario => mirrored,
        height => 18,
        walls => Walls ++ Second,
        robots => maps:merge(Free, Pairs)
    }.

%% Reflect only cells inside the aisle.
-spec reflect(integer()) -> integer().
reflect(X) when X >= 1, X =< 11 -> 12 - X;
reflect(X) -> X.
