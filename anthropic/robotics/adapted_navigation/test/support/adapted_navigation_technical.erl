%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(adapted_navigation_technical).
-moduledoc "Isolated test VM only. No Reviewer verdict or production activation.".
-export([exercise/1, install/1, preview/1]).

-doc "Run a captured candidate from the open-aisle incident through Scale.".
-spec exercise(binary()) -> map().
exercise(Source) ->
    false = os:getenv("ANTHROPIC_API_KEY"),
    "replay" = os:getenv("MODE"),
    {ok, _} = application:ensure_all_started(adapted_navigation),
    %% Mount an empty fixture directory to isolate an unapproved source.
    false = filelib:is_regular("/app/test/fixtures/replay/manifest.json"),
    Before = ready(2, 500),
    Incident = steps(4, Before),
    [[4, 3], [6, 3]] = positions(Incident),
    Pids = adapted_navigation_robot_sup:members(),
    ok = install(Source),
    Pids = adapted_navigation_robot_sup:members(),
    Complete = complete(Incident, 60),
    Pids = adapted_navigation_robot_sup:members(),
    [[1, 3], [9, 3]] = positions(Complete),
    [3, 3] = [maps:get(task, R) || R <- maps:get(robots, Complete)],
    accepted = issue(<<"scenario">>, #{<<"scenario">> => <<"fleet">>}),
    Fleet = ready(20, 500),
    Members = adapted_navigation_robot_sup:members(),
    [] = [P || P <- maps:values(Pids), lists:member(P, maps:values(Members))],
    Last = complete(Fleet, 160),
    #{running := false, moving := 0} = Last,
    34 = lists:sum([maps:get(task, R) - 1 || R <- maps:get(robots, Last)]),
    true = maps:get(completed_plans, Last) > 0,
    Members = adapted_navigation_robot_sup:members(),
    accepted = issue(<<"reset">>, #{}),
    accepted = issue(<<"scenario">>, #{<<"scenario">> => <<"retreat">>}),
    Corridor = ready(20, 500),
    Approach = steps(4, Corridor),
    Held = steps(15, Approach),
    #{repair := true, waits := 15} = Held,
    Pair = fun(W) ->
        [maps:get(pos, R) || #{id := Id} = R <- maps:get(robots, W), Id =:= 7 orelse Id =:= 14]
    end,
    true = Pair(Approach) =:= Pair(Held),
    #{version := 2, requests := 0, technical := true} = gen_server:call(
        adapted_navigation_code_manager, status
    ),
    #{
        before => [maps:get(pid, R) || R <- maps:get(robots, Before)],
        after_return => [maps:get(pid, R) || R <- maps:get(robots, Complete)],
        ticks => maps:get(tick, Complete),
        corridor_hold => Pair(Held),
        fleet => map_size(Members),
        tasks => [maps:get(task, R) - 1 || R <- maps:get(robots, Last)],
        reservations => maps:get(reservations, Last),
        finished => maps:get(completed_plans, Last),
        requests => 0
    }.

-doc "Exercise the actual loader in a test build, independently of approval.".
-spec install(binary()) -> ok.
install(Source) ->
    false = os:getenv("ANTHROPIC_API_KEY"),
    {ok, Artifact} = adapted_navigation_validator:validate(Source, candidate),
    #{technical := true} = sys:replace_state(adapted_navigation_code_manager, fun(
        #{version := 1, gate := closed, mode := <<"replay">>} = State
    ) ->
        {reply, ok, Updated} = adapted_navigation_code_manager:load_version(
            2, Artifact#{source => Source}, State
        ),
        Updated#{
            technical => true,
            failure => null,
            validation => passed,
            stages => [technical_load, no_reviewer_approval | maps:get(stages, State)]
        }
    end),
    ok.

%% Wait for all robot handshakes and the preceding reservation worker.
-spec ready(pos_integer(), non_neg_integer()) -> map().
ready(_, 0) ->
    error(barrier_timeout);
ready(Count, Remaining) ->
    case sys:get_state(adapted_navigation_simulation) of
        #{ready := Ready, pending := none} when map_size(Ready) =:= Count ->
            gen_server:call(adapted_navigation_simulation, snapshot);
        _ ->
            timer:sleep(5),
            ready(Count, Remaining - 1)
    end.

%% Dispatch against the current generation.
-spec issue(binary(), map()) -> atom().
issue(Action, Fields) ->
    #{epoch := Epoch, map_revision := Revision} = gen_server:call(
        adapted_navigation_simulation, snapshot
    ),
    gen_server:call(adapted_navigation_simulation, Fields#{
        <<"epoch">> => Epoch,
        <<"map_revision">> => Revision,
        <<"type">> => Action,
        <<"request_id">> => integer_to_binary(erlang:unique_integer([positive]))
    }).

%% Compare all occupied cells after each committed tick.
-spec positions(map()) -> [list()].
positions(State) -> [maps:get(pos, R) || R <- maps:get(robots, State)].

%% Assert exclusivity, obstacle safety and one-cell moves on every frame.
-spec steps(non_neg_integer(), map()) -> map().
steps(0, State) ->
    State;
steps(N, State) ->
    Old = positions(State),
    case maps:get(running, State) of
        false -> accepted = issue(<<"run">>, #{});
        true -> ok
    end,
    Next = next_tick(maps:get(tick, State), length(Old), 200),
    true = maps:get(tick, Next) =:= maps:get(tick, State) + 1,
    New = positions(Next),
    true = length(lists:usort(New)) =:= length(Old),
    lists:foreach(
        fun({From, To}) ->
            true = adapted_navigation_world:free(To, Next),
            true = adapted_navigation_world:distance(From, To) =< 1,
            true = From =:= To orelse not lists:member(To, Old)
        end,
        lists:zip(Old, New)
    ),
    steps(N - 1, Next).

%% Sample the application clock without driving it from the client.
-spec next_tick(integer(), integer(), integer()) -> map().
next_tick(_, _, 0) ->
    error(clock_timeout);
next_tick(Tick, Count, Attempts) ->
    case ready(Count, 500) of
        #{tick := Tick} ->
            timer:sleep(5),
            next_tick(Tick, Count, Attempts - 1);
        Next ->
            Next
    end.

%% Bound the round trip without advancing a synthetic clock.
-spec complete(map(), non_neg_integer()) -> map().
complete(#{leg := complete} = State, _) -> State;
complete(_, 0) -> error(no_return);
complete(State, N) -> complete(steps(1, State), N - 1).

-doc "Show a technical load only in the explicitly started offline test VM.".
-spec preview(binary()) -> no_return().
preview(Source) ->
    "replay" = os:getenv("MODE"),
    false = os:getenv("ANTHROPIC_API_KEY"),
    {ok, _} = application:ensure_all_started(adapted_navigation),
    watch(Source).

%% A negative capture has no approval. Load the test bytes separately after it ends.
-spec watch(binary()) -> no_return().
watch(Source) ->
    timer:sleep(200),
    World = gen_server:call(adapted_navigation_simulation, snapshot),
    Policy = gen_server:call(adapted_navigation_code_manager, status),
    case {World, Policy} of
        {#{scenario := open_aisle, epoch := Epoch, tick := 4}, #{
            phase := failed, version := 1, gate := closed, validation := passed
        }} ->
            ok = install(Source),
            case gen_server:call(adapted_navigation_simulation, snapshot) of
                #{epoch := Epoch, demo := Demo, running := false} ->
                    Action =
                        case Demo of
                            true -> <<"demo">>;
                            false -> <<"run">>
                        end,
                    issue(Action, #{});
                _ ->
                    ok
            end;
        _ ->
            ok
    end,
    watch(Source).
