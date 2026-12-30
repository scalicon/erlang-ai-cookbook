%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(adapted_navigation_simulation_SUITE).
-moduledoc "Controller integration tests.".
-export([all/0, learn/1, restart/1, closed_gate/1, resets/1, obstacles/1, parked/1]).

-doc "Enumerate test cases.".
-spec all() -> [atom()].
all() -> [learn, restart, closed_gate, resets, obstacles, parked].

-doc "Check the real missing capability and confrontation.".
-spec learn(list()) -> ok.
learn(_) ->
    run(open_aisle, fun() ->
        false = erlang:function_exported(adapted_navigation_motion, resolve_conflict, 3),
        accepted = issue(<<"demo">>, #{}),
        busy = issue(<<"reset">>, #{}),
        await_tick(4),
        busy = issue(<<"reset">>, #{}),
        #{robots := [#{pos := [4, 3], blocked := true}, #{pos := [6, 3], blocked := true}]} = snapshot(),
        Manager = adapted_navigation_code_manager,
        #{token := Token} = sys:get_state(Manager),
        gen_server:cast(Manager, {failed, Token}),
        #{gate := closed} = gen_server:call(Manager, status),
        accepted = issue(<<"reset">>, #{}),
        ok
    end).

-doc "Kill one busy robot and compare instance identities.".
-spec restart(list()) -> ok.
restart(_) ->
    run(fleet, fun() ->
        install_captured_policy(),
        accepted = issue(<<"run">>, #{}),
        await_tick(1),
        Before = adapted_navigation_robot_sup:members(),
        20 = map_size(Before),
        #{robots := [First | Others]} = snapshot(),
        Old = maps:get(1, Before),
        {planning, #{context := Context}} = sys:get_state(Old),
        exit(Old, kill),
        wait(
            fun() ->
                case maps:get(1, adapted_navigation_robot_sup:members(), undefined) of
                    New when is_pid(New), New =/= Old ->
                        case sys:get_state(New) of
                            {planning, #{context := NewContext}} -> Context =/= NewContext;
                            _ -> false
                        end;
                    _ ->
                        false
                end
            end,
            100
        ),
        #{robots := [Restored | Others]} = snapshot(),
        true = maps:remove(pid, First) =:= maps:remove(pid, Restored),
        true = maps:remove(1, Before) =:= maps:remove(1, adapted_navigation_robot_sup:members()),
        await_tick(2),
        #{gate := closed, requests := 0} = gen_server:call(adapted_navigation_code_manager, status),
        ok
    end).

%% Start each test in its own application lifetime.
-spec run(atom(), fun(() -> ok)) -> ok.
run(Name, Test) ->
    application:load(adapted_navigation),
    application:set_env(adapted_navigation, initial_map, Name),
    {ok, _} = application:ensure_all_started(adapted_navigation),
    try
        wait(
            fun() ->
                State = sys:get_state(adapted_navigation_simulation),
                map_size(maps:get(ready, State)) =:= map_size(maps:get(robots, State))
            end,
            100
        ),
        Test()
    after
        application:stop(adapted_navigation),
        %% A hot-loaded module outlives its application in the shared test VM.
        case erlang:function_exported(adapted_navigation_motion, resolve_conflict, 3) of
            true ->
                true = code:soft_purge(adapted_navigation_motion),
                {module, adapted_navigation_motion} = code:load_file(adapted_navigation_motion);
            false ->
                ok
        end
    end.

%% Observe the regular simulation clock.
-spec await_tick(integer()) -> ok.
await_tick(Number) ->
    wait(fun() -> maps:get(tick, snapshot()) >= Number end, 600).

%% Read controller state.
-spec snapshot() -> map().
snapshot() -> gen_server:call(adapted_navigation_simulation, snapshot).

%% Bound all asynchronous assertions.
-spec wait(fun(() -> boolean()), non_neg_integer()) -> ok.
wait(_, 0) ->
    ct:fail(timeout);
wait(Check, Left) ->
    case Check() of
        true ->
            ok;
        false ->
            timer:sleep(10),
            wait(Check, Left - 1)
    end.

-doc "Reject stale commands and prevent network use in Replay.".
-spec closed_gate(list()) -> ok.
closed_gate(_) ->
    run(open_aisle, fun() ->
        Manager = adapted_navigation_code_manager,
        #{gate := closed, requests := 0, model := Model} = gen_server:call(Manager, status),
        {error, closed} = adapted_navigation_anthropic:request(
            make_ref(), adapted_navigation_coder, #{}, Model
        ),
        denied = gen_server:call(Manager, {install, {0, 0, 0, []}, make_ref(), #{}}),
        accepted = issue(<<"run">>, #{}),
        await_tick(4),
        #{epoch := Epoch} = snapshot(),
        Command = #{
            <<"type">> => <<"run">>, <<"map_revision">> => 0, <<"request_id">> => <<"stale">>
        },
        stale = gen_server:call(adapted_navigation_simulation, Command#{<<"epoch">> => Epoch - 1}),
        #{gate := local, requests := 0} = gen_server:call(Manager, status),
        Pids = adapted_navigation_robot_sup:members(),
        wait(fun() -> maps:get(leg, snapshot()) =:= complete end, 2000),
        #{gate := closed, requests := 0, activation := 1, version := 2, validation := passed} =
            gen_server:call(Manager, status),
        Pids = adapted_navigation_robot_sup:members(),
        #{leg := complete, robots := [#{pos := [1, 3]}, #{pos := [9, 3]}]} = snapshot(),
        accepted = issue(<<"reset">>, #{}),
        ok
    end).

-doc "Four resets preserve v1 without reloading it.".
-spec resets(list()) -> ok.
resets(_) ->
    run(open_aisle, fun() ->
        lists:foreach(
            fun(_) ->
                #{epoch := Previous} = snapshot(),
                accepted = issue(<<"reset">>, #{}),
                #{epoch := Current, tick := 0} = snapshot(),
                true = Current > Previous
            end,
            lists:seq(1, 4)
        ),
        #{activation := 0, requests := 0} = gen_server:call(
            adapted_navigation_code_manager, status
        ),
        ok
    end).

-doc "Toggle free cells, preserve occupied cells and reset edits.".
-spec obstacles(list()) -> ok.
obstacles(_) ->
    run(open_aisle, fun() ->
        invalid = issue(<<"step">>, #{}),
        invalid = issue(<<"pause">>, #{}),
        #{epoch := Epoch} = snapshot(),
        rejected = issue(<<"scenario">>, #{<<"scenario">> => <<"learn">>}),
        #{epoch := Epoch, tick := 0} = snapshot(),
        rejected = issue(<<"toggle">>, #{<<"cell">> => [5, 3]}),
        #{blocks := [], map_revision := 0} = snapshot(),
        ok
    end),
    run(fleet, fun() ->
        rejected = issue(<<"toggle">>, #{<<"cell">> => [10, 4]}),
        #{editable := false, map_revision := 0} = snapshot(),
        ok
    end),
    run(retreat, fun() ->
        Toggle = fun(Cell) -> issue(<<"toggle">>, #{<<"cell">> => Cell}) end,
        lists:foreach(fun(Cell) -> rejected = Toggle(Cell) end, [
            [1, 1], [11, 1], [2, 2], [5, 2], [21, 3], [-1, 2], [3.5, 3]
        ]),
        #{blocks := Base, map_revision := 0} = snapshot(),
        accepted = Toggle([1, 4]),
        #{blocks := [[1, 4] | Base], map_revision := 1} = snapshot(),
        accepted = Toggle([1, 4]),
        #{blocks := Base, map_revision := 2} = snapshot(),
        accepted = Toggle([1, 4]),
        accepted = issue(<<"run">>, #{}),
        busy = issue(<<"scenario">>, #{<<"scenario">> => <<"learn">>}),
        busy = issue(<<"demo">>, #{}),
        rejected = Toggle([1, 4]),
        busy = issue(<<"run">>, #{}),
        #{blocks := [[1, 4] | Base], editable := false, map_revision := 3} = snapshot(),
        ok
    end).

%% Issue a command against the current generation.
-spec issue(binary(), map()) -> atom().
issue(Type, Fields) ->
    #{epoch := Epoch, map_revision := Revision} = snapshot(),
    gen_server:call(adapted_navigation_simulation, Fields#{
        <<"epoch">> => Epoch,
        <<"type">> => Type,
        <<"map_revision">> => Revision,
        <<"request_id">> => integer_to_binary(erlang:unique_integer([positive]))
    }).

-doc "Reproduce one parked partner and one blocked traveler with a captured v2.".
-spec parked(list()) -> ok.
parked(_) ->
    run(retreat, fun() ->
        Manager = adapted_navigation_code_manager,
        Sim = adapted_navigation_simulation,
        install_captured_policy(),
        Pids = adapted_navigation_robot_sup:members(),
        sys:replace_state(Sim, fun(#{robots := Robots} = State) ->
            Parked = (maps:get(7, Robots))#{pos => [10, 1], goals => [], task => 2},
            sys:replace_state(maps:get(7, Pids), fun({planning, Data}) ->
                {planning, Data#{robot => Parked}}
            end),
            State#{robots => Robots#{7 => Parked}}
        end),
        accepted = issue(<<"run">>, #{}),
        wait(fun() -> maps:get(waits, snapshot()) =:= 14 end, 800),
        #{repair := false} = snapshot(),
        wait(fun() -> maps:get(repair, snapshot()) end, 100),
        #{gate := local, requests := 0} = gen_server:call(Manager, status),
        #{waits := 15, robots := Fleet} = snapshot(),
        [#{pos := [10, 1], goals := []}] = [R || #{id := 7} = R <- Fleet],
        [#{pos := [11, 1], blocked := true}] = [R || #{id := 14} = R <- Fleet],
        Pids = adapted_navigation_robot_sup:members(),
        ok
    end).

%% Scale and Self-heal start with a verified v2 in the isolated test VM.
-spec install_captured_policy() -> ok.
install_captured_policy() ->
    {ok, Base} = file:read_file("/app/src/adapted_navigation_motion.erl"),
    {ok, Body} = file:read_file(
        "/app/test/fixtures/replay/learn/01/adapted_navigation_motion.erl.txt"
    ),
    {submit_candidate, Source, _} = adapted_navigation_agent:assemble(
        adapted_navigation_agent:editable(Base), {submit_candidate, Body}
    ),
    adapted_navigation_technical:install(Source).
