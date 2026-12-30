%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(adapted_navigation_router).
-moduledoc "Breadth-first route search.".
-export([route/3]).

-doc "Return future cells in travel order.".
-spec route(list(), list(), map()) -> [list()].
route(Start, Goal, World) ->
    search(queue:from_list([[Start]]), #{Start => true}, Goal, World).

%% Expand each cell once.
-spec search(queue:queue(), map(), list(), map()) -> [list()].
search(Queue, Seen, Goal, World) ->
    case queue:out(Queue) of
        {empty, _} ->
            [];
        {{value, [Goal | _] = Path}, _} ->
            tl(lists:reverse(Path));
        {{value, [Current | _] = Path}, Rest} ->
            Fresh = [
                Next
             || Next <- adapted_navigation_world:neighbors(Current, World),
                not is_map_key(Next, Seen)
            ],
            %% Break ties between equal BFS distances without prescribing a maneuver.
            Ordered =
                case World of
                    #{tie := Seed} ->
                        [
                            Cell
                         || {_, Cell} <- lists:sort([
                                {erlang:phash2({Seed, Cell}), Cell}
                             || Cell <- Fresh
                            ])
                        ];
                    _ ->
                        Fresh
                end,
            More = queue:from_list([[Next | Path] || Next <- Ordered]),
            search(
                queue:join(Rest, More), maps:merge(Seen, maps:from_keys(Fresh, true)), Goal, World
            )
    end.
