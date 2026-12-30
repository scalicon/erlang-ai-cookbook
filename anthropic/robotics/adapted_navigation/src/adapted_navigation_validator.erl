%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(adapted_navigation_validator).
-moduledoc "Disposable VM for restricted motion source checks.".
-export([check/2, validate/2, worker/0, contract/0]).

-doc "Describe supported syntax and pure calls.".
-spec contract() -> map().
contract() ->
    #{
        nodes => [
            var,
            atom,
            integer,
            nil,
            cons,
            tuple,
            map,
            map_field_assoc,
            map_field_exact,
            match,
            clause,
            'case',
            'if'
        ],
        operators => ['+', '-', '>', '<', '>=', '=<', '=:=', '=/=', 'andalso', 'orelse', 'not'],
        calls => [
            {erlang, is_integer, 1},
            {erlang, is_list, 1},
            {erlang, is_map, 1},
            {erlang, length, 1},
            {erlang, abs, 1},
            {erlang, min, 2},
            {erlang, max, 2},
            {maps, get, 2},
            {maps, get, 3},
            {maps, put, 3},
            {maps, keys, 1},
            {maps, values, 1},
            {maps, is_key, 2},
            {lists, reverse, 1},
            {lists, member, 2},
            {adapted_navigation_world, free, 2},
            {adapted_navigation_world, neighbors, 2},
            {adapted_navigation_world, distance, 2}
        ]
    }.

-doc "Check exact bytes with no caller-supplied paths.".
-spec check(binary(), baseline | candidate | repair) -> {ok, map()} | rejected.
check(Source, Kind) ->
    case validate(Source, Kind) of
        {error, _} -> rejected;
        Result -> Result
    end.

-doc "Report a bounded failure stage without exposing raw compiler output.".
-spec validate(binary(), atom()) -> {ok, map()} | {error, atom()}.
validate(Source, Kind) when
    is_binary(Source),
    byte_size(Source) =< 16384,
    (Kind =:= baseline orelse Kind =:= candidate orelse Kind =:= repair orelse Kind =:= cooperative)
->
    try
        run_worker(Source, Kind)
    catch
        _:_ -> {error, worker_start}
    end;
validate(_, _) ->
    {error, invalid_size}.

%% Run only the pinned OTP executable with the validator code directory.
-spec run_worker(binary(), atom()) -> {ok, map()} | {error, atom()}.
run_worker(Source, Kind) ->
    Root = filename:join([os:getenv("RUN"), "tmp", "validation"]),
    Path = filename:join(Root, binary_to_list(binary:encode_hex(crypto:strong_rand_bytes(16)))),
    ok = filelib:ensure_dir(Path),
    ok = file:make_dir(Path),
    ok = file:change_mode(Path, 8#700),
    try
        Args = [
            "+S",
            "1:1",
            "+hmax",
            "2000000",
            "-noshell",
            "-pa",
            filename:absname(filename:dirname(code:which(?MODULE))),
            "-s",
            atom_to_list(?MODULE),
            "worker"
        ],
        Clear = [
            {Name, false}
         || {Name, _} <- os:env(),
            not lists:member(Name, ["PATH", "LANG", "HOME", "TMPDIR", "ERL_CRASH_DUMP"])
        ],
        Port = open_port(
            {spawn_executable, "/usr/local/bin/erl"},
            [binary, exit_status, {args, Args}, {env, Clear}, {cd, Path}]
        ),
        Payload = base64:encode(term_to_binary({Kind, Source})),
        port_command(Port, [Payload, <<"\n">>]),
        Deadline = erlang:monotonic_time(millisecond) + 8000,
        collect(Port, <<>>, Deadline, crypto:hash(sha256, Source))
    catch
        _:_ -> {error, worker_protocol}
    after
        file:del_dir_r(Path)
    end.

%% Accept only a complete successful validation response.
-spec collect(port(), binary(), integer(), binary()) -> {ok, map()} | {error, atom()}.
collect(Port, Output, Deadline, Hash) ->
    receive
        {Port, {data, Bytes}} when byte_size(Output) + byte_size(Bytes) =< 131072 ->
            collect(Port, <<Output/binary, Bytes/binary>>, Deadline, Hash);
        {Port, {exit_status, 0}} ->
            <<Hash:32/binary, BeamHash:32/binary, Beam/binary>> = base64:decode(Output),
            BeamHash = crypto:hash(sha256, Beam),
            {ok, #{source_hash => Hash, beam_hash => BeamHash, beam => Beam}};
        {Port, {exit_status, Status}} ->
            {error, maps:get(Status, stages(), worker_exit)};
        {Port, _} ->
            port_close(Port),
            {error, output_limit}
    after max(0, Deadline - erlang:monotonic_time(millisecond)) ->
        port_close(Port),
        {error, validation_timeout}
    end.

-doc "Decode one bounded job in the temporary VM.".
-spec worker() -> no_return().
worker() ->
    try
        false = os:getenv("ANTHROPIC_API_KEY"),
        false = os:getenv("ANTHROPIC_AUTH_TOKEN"),
        {Kind, Source} = binary_to_term(base64:decode(io:get_line("")), [safe]),
        Beam = inspect(Source, Kind),
        ok = scenarios(Kind),
        erase(validation_stage),
        SourceHash = crypto:hash(sha256, Source),
        BeamHash = crypto:hash(sha256, Beam),
        io:put_chars(base64:encode(<<SourceHash/binary, BeamHash/binary, Beam/binary>>)),
        halt(0)
    catch
        %% A missing runtime dependency cannot be repaired by revising the candidate.
        error:undef ->
            halt(27);
        _:_ ->
            case get(validation_stage) of
                undefined -> halt(1);
                Status -> halt(Status)
            end
    end.

%% Check all forms before invoking the compiler.
-spec inspect(binary(), atom()) -> binary().
inspect(Source, Kind) ->
    put(validation_stage, 10),
    Text = unicode:characters_to_list(Source),
    {ok, Tokens, _} = erl_scan:string(Text),
    false = lists:keymember('?', 1, Tokens),
    Forms = forms(Tokens),
    [{attribute, _, module, adapted_navigation_motion} | Rest] = Forms,
    put(validation_stage, 11),
    Functions = [{{Name, Arity}, Clauses} || {function, _, Name, Arity, Clauses} <- Rest],
    Locals = maps:from_list(Functions),
    [attribute(Form) || Form <- Rest],
    [walk(Body, Locals) || {_, Body} <- Functions],
    %% These two primitives execute outside the bounded resolver worker.
    [primitive(maps:get({Name, 1}, Locals)) || Name <- [forward, backward]],
    put(validation_stage, 21),
    File = "adapted_navigation_motion.erl",
    ok = file:write_file(File, Source, [exclusive]),
    put(validation_stage, 13),
    {ok, adapted_navigation_motion, Beam, []} = compile:noenv_file(
        File,
        [binary, deterministic, return_errors, return_warnings, warnings_as_errors]
    ),
    put(validation_stage, 22),
    {ok, Source} = file:read_file(File),
    {ok, {adapted_navigation_motion, [{exports, Exports}, {imports, Imports}]}} =
        beam_lib:chunks(Beam, [exports, imports]),
    Base = [{forward, 1}, {backward, 1}, {module_info, 0}, {module_info, 1}],
    Expected =
        case Kind of
            baseline -> Base;
            _ -> [{resolve_conflict, 3} | Base]
        end,
    put(validation_stage, 14),
    true = lists:sort(Expected) =:= lists:sort(Exports),
    Allowed = [
        {erlang, get_module_info, 1}, {erlang, get_module_info, 2} | maps:get(calls, contract())
    ],
    Operators = [{erlang, Op, Arity} || Op <- maps:get(operators, contract()), Arity <- [1, 2]],
    %% OTP lowers maps:is_key/2 and maps:get/2 after the source allowlist check.
    %% Boolean short circuit expressions can generate error/1 for a non-boolean operand.
    %% Source calls to error/1 remain forbidden by walk/2.
    put(validation_stage, 23),
    Lowered = [{erlang, error, 1}, {erlang, is_map_key, 2}, {erlang, map_get, 2}],
    [] = Imports -- (Allowed ++ Operators ++ Lowered),
    put(validation_stage, 24),
    {module, adapted_navigation_motion} = code:load_binary(adapted_navigation_motion, File, Beam),
    put(validation_stage, 15),
    [2, 3] = adapted_navigation_motion:forward([[2, 3], [3, 3]]),
    [1, 3] = adapted_navigation_motion:backward([[1, 3]]),
    Beam.

%% Parse complete OTP token streams.
-spec forms(list()) -> list().
forms([]) ->
    [];
forms(Tokens) ->
    {Body, [Dot | More]} = lists:splitwith(fun(Token) -> element(1, Token) =/= dot end, Tokens),
    {ok, Form} = erl_parse:parse_form(Body ++ [Dot]),
    [Form | forms(More)].

%% Reject directives and non-text documentation.
-spec attribute(tuple()) -> ok.
attribute({function, _, _, _, _}) ->
    ok;
attribute({attribute, _, Name, _}) when Name =:= export; Name =:= spec; Name =:= type -> ok;
attribute({attribute, _, Name, Text}) when is_list(Text), Name =:= doc orelse Name =:= moduledoc ->
    true = lists:all(fun is_integer/1, Text),
    ok.

%% Visit every expression including patterns and guards.
-spec walk(term(), map()) -> list().
walk(Nodes, Locals) when is_list(Nodes) ->
    lists:append([walk(Node, Locals) || Node <- Nodes]);
walk({call, _, {atom, _, Name}, Args}, Locals) ->
    Key = {Name, length(Args)},
    case maps:is_key(Key, Locals) of
        true -> [Key | walk(Args, Locals)];
        false -> external(erlang, Name, Args, Locals)
    end;
walk({call, _, {remote, _, {atom, _, Module}, {atom, _, Name}}, Args}, Locals) ->
    external(Module, Name, Args, Locals);
walk(Node, Locals) when is_tuple(Node) ->
    [Tag, _ | Values] = tuple_to_list(Node),
    case Tag of
        op ->
            [Operator | Operands] = Values,
            true = lists:member(Operator, maps:get(operators, contract())),
            walk(Operands, Locals);
        _ ->
            true = lists:member(Tag, maps:get(nodes, contract())),
            walk(Values, Locals)
    end;
walk(Value, _) when is_atom(Value); is_integer(Value) -> [].

%% Match a static remote call by exact arity.
-spec external(atom(), atom(), list(), map()) -> list().
external(Module, Name, Args, Locals) ->
    true = lists:member({Module, Name, length(Args)}, maps:get(calls, contract())),
    walk(Args, Locals).

%% Keep the unmetered route primitives constant time.
-spec primitive(list()) -> ok.
primitive([{clause, _, [{cons, _, {var, _, Head}, _}], [], [{var, _, Head}]}]) -> ok.

%% Run independent bidirectional aisle checks before releasing any bytes.
-spec scenarios(atom()) -> ok.
scenarios(baseline) ->
    ok;
scenarios(cooperative) ->
    ok = scenarios(repair),
    ok = corridor(3, 10, 11, 10, 2),
    corridor(9, 2, 1, 2, 10);
scenarios(repair) ->
    ok = scenarios(candidate),
    Wall = (aisle())#{blocks => [[6, 2]]},
    Limits = #{horizon => 24, budget => 64, side => either},
    put(validation_stage, 18),
    ok = passing(Wall, Limits),
    ok = corridor(3, 5, 7, 10, 2),
    corridor(9, 7, 5, 2, 10);
scenarios(candidate) ->
    World = aisle(),
    Limits = #{horizon => 24, budget => 64, side => either},
    put(validation_stage, 17),
    ok = passing(World, Limits),

    #{robots := #{1 := First, 2 := Second}} = World,
    put(validation_stage, 25),
    lists:foreach(
        fun(Id) ->
            Occupant = #{id => Id, pos => [5, 4], goals => []},
            Busy = World#{robots => #{1 => First, 2 => Second, Id => Occupant}},
            case adapted_navigation_conflict:propose([1, 2], Busy, Limits) of
                hold -> ok;
                {escalate, Reason} when is_atom(Reason) -> ok;
                Plan -> {ok, _} = adapted_navigation_conflict:plan(Busy, [1, 2], Plan)
            end
        end,
        [100, -1]
    ),
    Reverse = World#{robots => #{1 => Second#{id => 1}, 2 => First#{id => 2}}},
    put(validation_stage, 19),
    passing(Reverse, Limits).

%% Use the same open geometry for both directions and the obstacle regression.
-spec aisle() -> map().
aisle() ->
    #{
        width => 11,
        height => 7,
        walls => [[X, Y] || X <- lists:seq(0, 10), Y <- [0, 1, 5, 6]],
        blocks => [],
        robots => #{
            1 => #{pos => [4, 3], goals => [[9, 3]], id => 1},
            2 => #{pos => [6, 3], goals => [[1, 3]], id => 2}
        }
    }.

%% Validate every step and the completed pass without prescribing a lane.
-spec passing(map(), map()) -> ok.
passing(World, Limits) ->
    #{robots := #{1 := #{pos := [StartA, 3]}, 2 := #{pos := [StartB, 3]}}} = World,
    Plan = adapted_navigation_conflict:propose([1, 2], World, Limits),
    {ok, Frames} = adapted_navigation_conflict:plan(World, [1, 2], Plan),
    #{1 := [EndFirst, 3], 2 := [EndSecond, 3]} = lists:last(Frames),
    true = (EndFirst - EndSecond) * (StartA - StartB) < 0,
    ok.

%% Require synchronized completion in both orientations of an isolated corridor.
-spec corridor(integer(), integer(), integer(), integer(), integer()) -> ok.
corridor(Pocket, First, Second, Goal, OtherGoal) ->
    Walls = [
        [X, Y]
     || X <- lists:seq(0, 12),
        Y <- lists:seq(0, 2),
        [X, Y] =/= [Pocket, 0],
        Y =/= 1 orelse X =:= 0 orelse X =:= 12
    ],
    Parked = First =:= Goal,
    Goals =
        case Parked of
            true -> [];
            false -> [[Goal, 1]]
        end,
    World = #{
        scenario => retreat,
        width => 13,
        height => 3,
        walls => Walls,
        blocks => [],
        robots => #{
            7 => #{id => 7, pos => [First, 1], goals => Goals},
            14 => #{id => 14, pos => [Second, 1], goals => [[OtherGoal, 1]]}
        }
    },
    Limits = #{horizon => 24, budget => 64, side => either},
    put(
        validation_stage,
        case Parked of
            true -> 26;
            false -> 20
        end
    ),
    Proposed = adapted_navigation_conflict:propose([7, 14], World, Limits),
    {ok, Frames} = adapted_navigation_conflict:plan(World, [7, 14], Proposed),
    #{7 := [Goal, 1], 14 := [OtherGoal, 1]} = lists:last(Frames),
    Closed = World#{blocks => [[Pocket, 0]]},
    case adapted_navigation_conflict:propose([7, 14], Closed, Limits) of
        hold -> ok;
        {escalate, Reason} when is_atom(Reason) -> ok
    end.

%% Map fixed child exit statuses to a closed failure vocabulary.
-spec stages() -> map().
stages() ->
    #{
        10 => parse,
        11 => forbidden_syntax_or_call,
        13 => compile_or_warning,
        14 => beam_contract,
        15 => baseline_smoke,
        17 => bilateral_pass,
        18 => alternate_lane,
        19 => reverse_trip,
        20 => corridor,
        21 => worker_write,
        22 => worker_integrity,
        23 => unexpected_import,
        24 => worker_load,
        25 => occupied_cell,
        26 => yield_return,
        27 => worker_dependency
    }.
