%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(adapted_navigation_world_tests).
-moduledoc "Geometry and reservation regression tests.".

-include_lib("eunit/include/eunit.hrl").

%% Verify every supplied map.
-spec maps_test() -> ok.
maps_test() ->
    lists:foreach(
        fun(Name) ->
            World = adapted_navigation_world:load(Name),
            Robots = maps:get(robots, World),
            ?assertEqual(
                case Name of
                    open_aisle -> 2;
                    _ -> 20
                end,
                map_size(Robots)
            ),
            [
                ?assert(adapted_navigation_world:free(maps:get(pos, Robot), World))
             || Robot <- maps:values(Robots)
            ]
        end,
        [open_aisle, fleet, retreat, retreat_stress]
    ).

%% Reject walls and boundaries.
-spec floor_test() -> ok.
floor_test() ->
    World = adapted_navigation_world:load(open_aisle),
    ?assertNot(adapted_navigation_world:free([-1, 3], World)),
    ?assertNot(adapted_navigation_world:free([3, 0], World)),
    ?assertNot(adapted_navigation_world:free([11, 3], World)),
    ?assertEqual(8, length(adapted_navigation_router:route([1, 3], [9, 3], World))).

%% Reject swaps and propagate stationary occupancy.
-spec collision_test() -> ok.
collision_test() ->
    Positions = #{1 => [1, 3], 2 => [2, 3], 3 => [3, 3]},
    Robots = maps:map(fun(_, Cell) -> #{pos => Cell} end, Positions),
    World = (adapted_navigation_world:load(open_aisle))#{robots => Robots},
    ?assertEqual(
        Positions, adapted_navigation_conflict:reserve(World, #{1 => [2, 3], 2 => [1, 3]})
    ),
    ?assertEqual(
        Positions, adapted_navigation_conflict:reserve(World, #{1 => [2, 3], 2 => [3, 3]})
    ).

%% Check baseline source and reject a forbidden import before loading.
-spec validation_test() -> ok.
validation_test() ->
    {ok, Source} = file:read_file("/app/src/adapted_navigation_motion.erl"),
    ?assertMatch({ok, #{beam := _}}, adapted_navigation_validator:check(Source, baseline)),
    Invalid = binary:replace(Source, <<"    Next.">>, <<"    os:getenv(Next).">>),
    ?assertEqual(rejected, adapted_navigation_validator:check(Invalid, baseline)),
    ?assertEqual(
        rejected, adapted_navigation_validator:check(<<Source/binary, "unfinished">>, baseline)
    ).

%% Confirm the corridor oracle without giving a route to any robot.
-spec corridor_test() -> ok.
corridor_test() ->
    World = adapted_navigation_world:load(retreat),
    Start = {[5, 1], [7, 1]},
    Goal = {[10, 1], [2, 1]},
    Closed = World#{blocks => [[3, 0] | maps:get(blocks, World)]},
    ?assertEqual(
        {reachable, 7}, adapted_navigation_conflict:reachability(Start, Goal, World#{blocks => []})
    ),
    ?assertEqual({reachable, 13}, adapted_navigation_conflict:reachability(Start, Goal, World)),
    ?assertEqual({unreachable, 55}, adapted_navigation_conflict:reachability(Start, Goal, Closed)).

%% Synthetic negative test for the right wall. No model output is involved.
-spec wall_test() -> ok.
wall_test() ->
    Robots = #{1 => #{pos => [4, 3]}, 2 => #{pos => [6, 3]}},
    World = (adapted_navigation_world:load(open_aisle))#{robots => Robots, blocks => [[6, 2]]},
    Invalid = {plan, #{1 => [[4, 4]], 2 => [[6, 2]]}},
    ?assertEqual(rejected, adapted_navigation_conflict:plan(World, [1, 2], Invalid)),
    ?assertEqual(rejected, adapted_navigation_conflict:plan(World, [1, 2], {plan, #{}})).

%% The route primitives run directly in the robot process.
-spec primitive_test() -> ok.
primitive_test() ->
    {ok, Source} = file:read_file("/app/src/adapted_navigation_motion.erl"),
    ?assertMatch({ok, _}, adapted_navigation_validator:check(Source, baseline)),
    Recursive = binary:replace(Source, <<"    Previous.">>, <<"    backward([Previous]).">>),
    ?assertMatch(
        {error, forbidden_syntax_or_call},
        adapted_navigation_validator:validate(Recursive, baseline)
    ).

%% Check the second pocket and reflected endpoints.
-spec mirror_test() -> ok.
mirror_test() ->
    World = adapted_navigation_world:load(mirrored),
    #{robots := Robots, width := 21, height := 18} = World,
    ?assertEqual(20, map_size(Robots)),
    ?assertEqual(20, length(lists:usort([maps:get(pos, Robot) || Robot <- maps:values(Robots)]))),
    ?assert(adapted_navigation_world:free([9, 4], World)),
    ?assertNot(adapted_navigation_world:free([3, 4], World)),
    Extra = [[X, Y] || X <- [5, 6, 7], Y <- [4, 6]],
    Updated = World#{blocks => Extra ++ maps:get(blocks, World)},
    ?assertEqual(
        {reachable, 13},
        adapted_navigation_conflict:reachability({[7, 5], [5, 5]}, {[2, 5], [10, 5]}, Updated)
    ).

%% Shared targets and dependency chains form independent groups.
-spec groups_test() -> ok.
groups_test() ->
    Robots = #{Id => #{id => Id, pos => [Id, 1]} || Id <- lists:seq(1, 6)},
    Moves = #{1 => [2, 1], 2 => [3, 1], 5 => [5, 2], 6 => [5, 2]},
    ?assertEqual(
        [[1, 2, 3], [5, 6]], adapted_navigation_conflict:groups(#{robots => Robots}, Moves)
    ).

%% Exercise arbitration independently from the unavailable Claude policy.
-spec reservation_stress_test_() -> tuple().
reservation_stress_test_() ->
    {timeout, 60, fun() ->
        lists:foreach(
            fun(Seed) ->
                World = adapted_navigation_world:load(fleet),
                Random = rand:seed_s(exsss, {Seed, 41, 93}),
                stress(World, Random, 1000)
            end,
            [7, 53, 2026]
        )
    end}.

%% Check every single-frame invariant against seeded neighboring proposals.
-spec stress(map(), rand:state(), non_neg_integer()) -> ok.
stress(_, _, 0) ->
    ok;
stress(#{robots := Robots} = World, Random, Left) ->
    {Samples, NextRandom} = lists:mapfoldl(
        fun({Id, #{pos := Position}}, Generator) ->
            Options = [Position | adapted_navigation_world:neighbors(Position, World)],
            {Choice, Updated} = rand:uniform_s(length(Options), Generator),
            {{Id, lists:nth(Choice, Options)}, Updated}
        end,
        Random,
        lists:sort(maps:to_list(Robots))
    ),
    Moves = maps:from_list(Samples),
    Result = adapted_navigation_conflict:reserve(World, Moves),
    Result = adapted_navigation_conflict:reserve(World, maps:from_list(lists:reverse(Samples))),
    20 = length(lists:usort(maps:values(Result))),
    Old = [maps:get(pos, Robot) || Robot <- maps:values(Robots)],
    Next = maps:map(
        fun(Id, #{pos := Cell} = Robot) ->
            Target = maps:get(Id, Result),
            true = adapted_navigation_world:free(Target, World),
            true = adapted_navigation_world:distance(Cell, Target) =< 1,
            true = Cell =:= Target orelse not lists:member(Target, Old),
            Robot#{pos => Target}
        end,
        Robots
    ),
    stress(World#{robots => Next}, NextRandom, Left - 1).

%% Reject unsafe constructs even if the baseline behavior could still pass.
-spec syntax_controls_test_() -> tuple().
syntax_controls_test_() ->
    {timeout, 45, fun() ->
        {ok, Source} = file:read_file("/app/src/adapted_navigation_motion.erl"),
        Cases = [
            <<"    erlang:error(Next).">>,
            <<"    self() ! Next.">>,
            <<"    apply(erlang, hd, [Next]).">>,
            <<"    case Next of [] -> file:list_dir([]); _ -> Next end.">>,
            <<"    (fun(Value) -> Value end)(Next).">>,
            <<"    [Item || Item <- Next].">>,
            <<"    list_to_atom(Next).">>,
            <<"    forward([Next]).">>
        ],
        lists:foreach(
            fun(Replacement) ->
                Candidate = binary:replace(Source, <<"    Next.">>, Replacement),
                ?assertNotEqual(Source, Candidate),
                ?assertEqual(rejected, adapted_navigation_validator:check(Candidate, baseline))
            end,
            Cases
        ),
        ?assertEqual(
            rejected, adapted_navigation_validator:check(binary:copy(<<"x">>, 16385), candidate)
        )
    end}.

%% The temporary validator must never inherit a provider credential.
-spec credential_isolation_test() -> ok.
credential_isolation_test() ->
    false = os:getenv("ANTHROPIC_API_KEY"),
    false = os:getenv("ANTHROPIC_AUTH_TOKEN"),
    {ok, Source} = file:read_file("/app/src/adapted_navigation_motion.erl"),
    try
        true = os:putenv("ANTHROPIC_API_KEY", "synthetic-validator-test"),
        true = os:putenv("ANTHROPIC_AUTH_TOKEN", "synthetic-token-test"),
        ?assertMatch({ok, _}, adapted_navigation_validator:check(Source, baseline))
    after
        os:unsetenv("ANTHROPIC_API_KEY"),
        os:unsetenv("ANTHROPIC_AUTH_TOKEN")
    end.

%% Ensure a rejection leaves a precise safe stage and no compiler dump.
-spec diagnostic_test() -> ok.
diagnostic_test() ->
    {ok, Source} = file:read_file("/app/src/adapted_navigation_motion.erl"),
    BadCall = binary:replace(Source, <<"    Next.">>, <<"    os:getenv(Next).">>),
    ?assertEqual(
        {error, forbidden_syntax_or_call}, adapted_navigation_validator:validate(BadCall, baseline)
    ),
    ?assertEqual(
        {error, parse}, adapted_navigation_validator:validate(<<"incomplete">>, candidate)
    ),
    ?assertEqual({error, beam_contract}, adapted_navigation_validator:validate(Source, candidate)).

%% Unknown infrastructure outcomes stop both review and subsequent submissions.
-spec infrastructure_gate_test() -> ok.
infrastructure_gate_test() ->
    Token = make_ref(),
    Initial = #{gate => open, token => Token, stages => [], phase => validating},
    lists:foreach(
        fun(Reason) ->
            {reply, stop, Closed} = adapted_navigation_code_manager:handle_call(
                {validation, Token, 1, Reason}, {self(), make_ref()}, Initial
            ),
            ?assertMatch(#{gate := closed, phase := failed, validation := Reason}, Closed),
            ?assertNot(maps:is_key(token, Closed))
        end,
        [
            worker_exit,
            worker_integrity,
            worker_dependency,
            worker_protocol,
            validation_timeout,
            unexpected_import,
            unknown_failure
        ]
    ),
    {reply, ok, #{gate := open}} = adapted_navigation_code_manager:handle_call(
        {validation, Token, 1, alternate_lane}, {self(), make_ref()}, Initial
    ),
    ok.

%% The resolver and both agents see occupied cells independently of numeric ID range.
-spec occupant_snapshot_test() -> ok.
occupant_snapshot_test() ->
    #{robots := Robots} = World = adapted_navigation_world:load(open_aisle),
    lists:foreach(
        fun(Id) ->
            Full = World#{
                blocks => [[2, 2]], robots => Robots#{Id => #{id => Id, pos => [5, 4], goals => []}}
            },
            View = adapted_navigation_conflict:snapshot([1, 2], Full),
            ?assertEqual([1, 2], lists:sort(maps:keys(maps:get(robots, View)))),
            ?assertNot(adapted_navigation_world:free([5, 4], View)),
            ?assertNot(adapted_navigation_world:free([2, 2], View)),
            ?assert(adapted_navigation_world:free([4, 4], View))
        end,
        [3, 64, 65, 100, -1]
    ).

%% Exercise the actual parked incident and reject a plan that abandons the station.
-spec parked_test() -> ok.
parked_test() ->
    World = adapted_navigation_world:load(retreat),
    Start = {[10, 1], [11, 1]},
    Goal = {[10, 1], [2, 1]},
    ?assertMatch(
        {reachable, N} when N =< 24, adapted_navigation_conflict:reachability(Start, Goal, World)
    ),
    Robots = #{7 => #{pos => [10, 1], goals => []}, 14 => #{pos => [11, 1], goals => [[2, 1]]}},
    Invalid = {plan, #{7 => [[9, 1]], 14 => [[11, 1]]}},
    ?assertEqual(
        rejected, adapted_navigation_conflict:plan(World#{robots => Robots}, [7, 14], Invalid)
    ),
    {ok, Old} = file:read_file(
        "/app/test/fixtures/historical/self_heal/02/adapted_navigation_motion.erl.txt"
    ),
    ?assertEqual({error, yield_return}, adapted_navigation_validator:validate(Old, cooperative)).
