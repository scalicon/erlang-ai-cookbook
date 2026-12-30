%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(adapted_navigation_agent).
-moduledoc "Role-specific turns with coordinator-owned workflow sequencing.".
-behaviour(gen_statem).
-export([start_link/1, init/1, callback_mode/0, handle_event/4, params/3, format_status/1]).

-ifdef(TEST).
-export([record_usage/4, capture/5, record_validation/5, editable/1, assemble/2]).
-endif.

-doc "Keep provider content out of OTP status and crash reports.".
-spec format_status(map()) -> map().
format_status(Status) -> maps:map(fun(_, _) -> redacted end, Status).

-doc "Start a registered role.".
-spec start_link(atom()) -> gen_statem:start_ret().
start_link(Role) -> gen_statem:start_link({local, Role}, ?MODULE, Role, []).

-doc "Begin without a workflow.".
-spec init(atom()) -> tuple().
init(Role) ->
    process_flag(sensitive, true),
    {ok, idle, #{role => Role}}.

-doc "Use event dispatch.".
-spec callback_mode() -> handle_event_function.
callback_mode() -> handle_event_function.

-doc "Run one turn per supervised role. The coordinator monitors the workflow separately.".
-spec handle_event(term(), term(), atom(), map()) -> term().
handle_event(
    cast, {start, Token, Snapshot, Model}, idle, #{role := adapted_navigation_coordinator} = Data
) ->
    {_, Monitor} = spawn_monitor(fun() -> workflow(Token, Snapshot, Model) end),
    {next_state, working, Data#{monitor => Monitor, token => Token}};
handle_event({call, From}, {turn, Token, Phase, Model, Input}, _, #{role := Role}) ->
    Reply =
        try
            turn(Token, Role, Phase, Model, Input)
        catch
            Class:_:Stack ->
                log_failure(Role, Class, Stack),
                failed
        end,
    {keep_state_and_data, [{reply, From, Reply}]};
handle_event(info, {'DOWN', Ref, process, _, Reason}, _, #{monitor := Ref, token := Token} = Data) ->
    case Reason of
        normal -> ok;
        _ -> gen_server:cast(adapted_navigation_code_manager, {failed, Token})
    end,
    {next_state, idle, maps:without([monitor, token], Data)};
handle_event(_, _, _, _) ->
    keep_state_and_data.

%% Never print exception arguments or stack frames containing provider data.
-spec log_failure(atom(), atom(), list()) -> integer().
log_failure(Role, Class, Stack) ->
    Location = [
        {Function, proplists:get_value(line, Info)}
     || {?MODULE, Function, _, Info} <- Stack
    ],
    adapted_navigation_app:event(error, "~p local failure class=~p location=~p", [
        Role, Class, lists:sublist(Location, 1)
    ]).

%% Keep the three role inputs separate.
-spec workflow(reference(), map(), binary() | replay) -> ok.
workflow(Token, Snapshot, Model) ->
    process_flag(sensitive, true),
    try
        #{base := Base, version := Version} = Snapshot,
        {Incident, Participants} =
            case Version of
                1 -> {capability_missing, [1, 2]};
                2 -> {persistent_conflict, [7, 14]}
            end,
        View = adapted_navigation_conflict:snapshot(Participants, Snapshot),
        Report = #{
            incident => Incident,
            robots => maps:get(robots, View),
            capability => <<"resolve_conflict/3">>
        },
        Coordinator = adapted_navigation_coordinator,
        {request_implementation, Task} = ask(Coordinator, detected, Token, Model, Report),
        Input = #{incident => Incident, snapshot => View, source => Base, instruction => Task},
        draft(Token, Model, Input, 1)
    catch
        Class:_:Stack ->
            log_failure(workflow, Class, Stack),
            gen_server:cast(adapted_navigation_code_manager, {failed, Token})
    end.

%% Submit each immutable source to the isolated validator once.
-spec draft(reference(), binary() | replay, map(), integer()) -> ok.
draft(Token, _Model, _Input, 4) ->
    gen_server:cast(adapted_navigation_code_manager, {failed, Token});
draft(Token, Model, Input, Number) when Number =< 3 ->
    {Prefix, Blocks} = Base = editable(maps:get(source, Input)),
    Numbered = [#{id => N, text => Text} || {N, Text} <- lists:enumerate(Blocks)],
    Request = maps:remove(source, Input#{
        editable_blocks => Numbered, max_body_bytes => 16384 - byte_size(Prefix)
    }),
    Reply = ask(adapted_navigation_coder, drafting, Token, Model, Request),
    case assemble(Base, Reply) of
        {submit_candidate, Source, _} when Source =:= map_get(source, Input) ->
            gen_server:cast(adapted_navigation_code_manager, {unchanged, Token});
        {submit_candidate, Source, Changes} ->
            case Model of
                replay -> replay_preview(Token, Source);
                _ -> ok
            end,
            ok = manager({candidate_source, Token, Source}),
            Kind =
                case maps:get(incident, Input) of
                    capability_missing -> candidate;
                    persistent_conflict -> cooperative
                end,
            Result = adapted_navigation_validator:validate(Source, Kind),
            Id = binary:encode_hex(crypto:hash(sha256, Source)),
            Verdict =
                case Result of
                    {ok, _} -> passed;
                    {error, Reason} -> Reason
                end,
            record_validation(Model, Number, Id, Verdict, Result),
            Decision = manager({validation, Token, Number, Verdict}),
            case {Decision, Result} of
                {stop, _} ->
                    ok;
                {ok, {ok, Artifact}} ->
                    review(Token, Model, Input, Number, Artifact#{source => Source}, Id, Changes);
                {ok, {error, Verdict}} ->
                    draft(Token, Model, Input#{source => Source, feedback => Verdict}, Number + 1)
            end;
        {error, Reason} ->
            gen_server:cast(adapted_navigation_code_manager, {coder_error, Token, Reason});
        failed ->
            gen_server:cast(adapted_navigation_code_manager, {failed, Token})
    end.

%% Preserve both primitives. Only the initial Live draft needs a new export.
-spec editable(binary()) -> {binary(), [binary()]}.
editable(Source) ->
    [Notice, Header, Forward, Backward | Body] = binary:split(
        string:trim(Source, trailing, "\n"), <<"\n\n">>, [global]
    ),
    Exports = binary:replace(Header, <<"backward/1]).">>, <<"backward/1, resolve_conflict/3]).">>),
    Module = binary:replace(
        Exports,
        <<"Baseline route primitives.">>,
        <<"Route primitives and two-robot conflict resolution.">>
    ),
    Prefix = binary:join([Notice, Module, Forward, Backward, <<>>], <<"\n\n">>),
    {Prefix, Body}.

%% Replay and Live use the same unmodified tool input.
-spec assemble({binary(), [binary()]}, term()) -> term().
assemble({Prefix, []}, {submit_candidate, Text}) ->
    assembled(Prefix, [string:trim(Text, trailing, "\n")], [1]);
assemble({Prefix, Blocks}, {submit_candidate, <<"%% replace ", Patch/binary>>}) ->
    try
        Edits = binary:split(Patch, <<"\n%% replace ">>, [global]),
        {Parts, Changes} = replace_blocks(Edits, Blocks, 1, 1),
        assembled(Prefix, Parts, Changes)
    catch
        error:badarg -> {error, invalid_edit_range};
        error:function_clause -> {error, invalid_edit_range};
        error:{badmatch, _} -> {error, invalid_edit_range}
    end;
assemble(_, {submit_candidate, _}) ->
    {error, missing_edit_header};
assemble(_, Other) ->
    Other.

%% Consume ordered, disjoint ranges without parsing untrusted Erlang in the server.
-spec replace_blocks([binary()], [binary()], pos_integer(), pos_integer()) -> {list(), list()}.
replace_blocks([], Blocks, _, _) ->
    {Blocks, []};
replace_blocks([Edit | Rest], Blocks, Index, Output) ->
    [Header, Text] = binary:split(Edit, <<"\n">>),
    [From, To] = [binary_to_integer(N) || N <- binary:split(Header, <<"-">>), byte_size(N) =< 5],
    true = From >= Index andalso To >= From,
    {Keep, Remaining} = lists:split(From - Index, Blocks),
    Tail = lists:nthtail(To - From + 1, Remaining),
    Replacement = string:trim(Text, trailing, "\n"),
    true = Replacement =/= <<>>,
    Position = Output + length(Keep),
    {Next, Changes} = replace_blocks(Rest, Tail, To + 1, Position + 1),
    {Keep ++ [Replacement | Next], [Position | Changes]}.

%% Apply the existing size limit to the whole module and locate the edits for review.
-spec assembled(binary(), [binary()], [pos_integer()]) -> tuple().
assembled(Prefix, Parts, Changes) ->
    Body = binary:join(Parts, <<"\n\n">>),
    Source = <<Prefix/binary, (string:trim(Body, trailing, "\n"))/binary, "\n">>,
    case byte_size(Source) =< 16384 of
        false ->
            {error, source_too_large};
        true ->
            {Lines, _} = lists:mapfoldl(
                fun(Part, Start) ->
                    End = Start + length(binary:matches(Part, <<"\n">>)),
                    {[Start, End], End + 2}
                end,
                1 + length(binary:matches(Prefix, <<"\n">>)),
                Parts
            ),
            {submit_candidate, Source, [lists:nth(I, Lines) || I <- Changes]}
    end.

%% Bind approval to this exact submission, never to its predecessor.
-spec review(reference(), binary() | replay, map(), integer(), map(), binary(), list()) -> ok.
review(Token, Model, Input, Number, #{source := Source} = Artifact, Id, Changes) ->
    Review = (maps:with([incident, snapshot], Input))#{
        candidate_id => Id, candidate => Source, validation => passed, changed_lines => Changes
    },
    Manager = adapted_navigation_code_manager,
    case ask(adapted_navigation_reviewer, reviewing, Token, Model, Review) of
        {approve_candidate, Id} ->
            Approval =
                {approved, Token, maps:get(source_hash, Artifact), maps:get(beam_hash, Artifact)},
            ok = gen_server:call(Manager, Approval),
            adapted_navigation_simulation ! {candidate, Token, Artifact},
            ok;
        {request_changes, Message} ->
            case gen_server:call(Manager, {changes, Token, Message}) of
                revise ->
                    draft(Token, Model, Input#{source => Source, feedback => Message}, Number + 1);
                stop ->
                    ok
            end;
        _ ->
            gen_server:cast(Manager, {review_invalid, Token})
    end.

%% Pace recorded source in the workflow process. Only the intact candidate is validated.
-spec replay_preview(reference(), binary()) -> ok.
replay_preview(Token, Source) ->
    Ends = lists:enumerate(binary:matches(Source, <<"\n">>)),
    lists:foreach(
        fun(Offset) ->
            Prefix = binary:part(Source, 0, Offset),
            ok = manager({replay_preview, Token, Prefix}),
            timer:sleep(100)
        end,
        [Pos || {N, {Pos, _}} <- Ends, N rem 4 =:= 0]
    ).

%% Set the phase before issuing a single bounded request.
-spec ask(atom(), atom(), reference(), binary() | replay, map()) -> term().
ask(Role, Phase, Token, Model, Input) ->
    ok = manager({stage, Token, Phase}),
    gen_statem:call(Role, {turn, Token, Phase, Model, Input}, 125000).

%% Serialize workflow changes through the permit owner.
-spec manager(tuple()) -> term().
manager(Message) -> gen_server:call(adapted_navigation_code_manager, Message).

%% Request a tool turn and record only admitted structured fields.
-spec turn(reference(), atom(), atom(), binary() | replay, map()) -> term().
turn(Token, Role, Phase, replay, _) ->
    timer:sleep(1000),
    case manager({next, Token, Role, Phase}) of
        {ok, Response} -> decode(Role, Phase, Response, replay, Token);
        _ -> failed
    end;
turn(Token, Role, Phase, Model, Input) ->
    adapted_navigation_app:event(info, "~p request started model=~p", [Role, Model]),
    Started = erlang:monotonic_time(millisecond),
    Live = adapted_navigation_anthropic:request(Token, Role, params(Role, Phase, Input), Model),
    record_usage(Role, Phase, Live, erlang:monotonic_time(millisecond) - Started),
    case manager({response, Token, accounting(Live)}) of
        ok ->
            {ok, Response} = Live,
            decode(Role, Phase, Response, Model, Token);
        denied ->
            failed
    end.

%% Only pass usage and response identity to the manager.
-spec accounting(tuple()) -> tuple().
accounting({ok, Response}) -> {ok, maps:with([id, usage], Response)};
accounting({error, _} = Failure) -> Failure.

%% Process only successfully accounted responses.
-spec decode(atom(), atom(), map(), binary() | replay, reference()) -> term().
decode(Role, Phase, Response, Model, Token) ->
    case adapted_navigation_agent_tools:decode(Role, Phase, Response) of
        {ok, Action, ToolId, Value} ->
            case Model of
                replay -> ok;
                _ -> capture(Role, Phase, Action, ToolId, Value)
            end,
            %% Only the accepted tool fields may cross the console boundary.
            [Tool] = [
                Block
             || #{<<"type">> := <<"tool_use">>} = Block <- maps:get(blocks, Response)
            ],
            Public = maps:with([<<"type">>, <<"id">>, <<"name">>, <<"input">>], Tool),
            ok = manager({tool, Token, Phase, Public}),
            {Action, Value};
        {error, Reason} = Error ->
            adapted_navigation_app:event(warning, "~p response rejected reason=~p", [Role, Reason]),
            Error
    end.

%% Persist sanitized tool turns in a private run directory.
-spec capture(atom(), atom(), atom(), binary(), binary()) -> ok.
capture(Role, Phase, Action, ToolId, Value) ->
    append("turns.jsonl", erlang:system_time(millisecond), #{
        role => Role,
        phase => Phase,
        action => Action,
        id => ToolId,
        value => Value
    }).

%% Both roles see the same runtime facts, with extra tests only for repair.
-spec prompt(atom(), map()) -> binary().
prompt(detected, _) ->
    instructions("coordinator.md");
prompt(Phase, Input) ->
    Role =
        case Phase of
            drafting -> "coder.md";
            reviewing -> "reviewer.md"
        end,
    Extra =
        case Input of
            #{incident := persistent_conflict} -> instructions("repair.md");
            _ -> <<>>
        end,
    iolist_to_binary([instructions(Role), instructions("motion.md"), Extra, rules()]).

%% Read the versioned system message from the application.
-spec instructions(string()) -> binary().
instructions(File) ->
    {ok, Text} = file:read_file(
        filename:join([code:priv_dir(adapted_navigation), "prompts", File])
    ),
    Text.

%% Share the validator vocabulary between the two technical roles.
-spec rules() -> binary().
rules() ->
    #{calls := Calls, operators := Ops, nodes := Nodes} = adapted_navigation_validator:contract(),
    Externals = [
        io_lib:format("~s:~s/~B", [Module, Name, Arity])
     || {Module, Name, Arity} <- Calls
    ],
    iolist_to_binary([
        "Allowed AST ",
        io_lib:format("~w", [Nodes]),
        " operators ",
        io_lib:format("~w", [Ops]),
        " local calls and only these external calls: ",
        lists:join(" ", Externals)
    ]).

-doc "Build the exact Messages body used by Live and injected transport checks.".
-spec params(atom(), atom(), map()) -> map().
params(Role, Phase, Input) ->
    Prompt = prompt(Phase, Input),
    #{
        system => Prompt,
        messages => messages(Input),
        tools => adapted_navigation_agent_tools:tools(Role, Phase),
        output_config => #{effort => <<"low">>},
        tool_choice => #{type => <<"auto">>, disable_parallel_tool_use => true}
    }.

%% Return the exact assistant content only to the same Coder conversation.
-spec messages(map()) -> [map()].
messages(#{history := {Previous, Blocks, ToolId}} = Input) ->
    Feedback = iolist_to_binary(json:encode(maps:with([feedback, validation], Input))),
    Result = #{type => <<"tool_result">>, tool_use_id => ToolId, content => Feedback},
    Previous ++
        [#{role => <<"assistant">>, content => Blocks}, #{role => <<"user">>, content => [Result]}];
messages(Input) ->
    Body =
        case Input of
            #{feedback := Reason} -> Input#{feedback => feedback(Reason)};
            _ -> Input
        end,
    [#{role => <<"user">>, content => iolist_to_binary(json:encode(Body))}].

%% Explain behavioral failures while preserving the reviewer's own feedback.
-spec feedback(atom() | binary()) -> atom() | binary().
feedback(occupied_cell) ->
    <<"A non-participant occupies [5,4]. Check every step or hold.">>;
feedback(corridor) ->
    <<"Both moving robots must finish. Check the reflected and sealed corridor.">>;
feedback(yield_return) ->
    <<"Yield and return the parked robot in one plan. Check reflection and sealed pocket.">>;
feedback(alternate_lane) ->
    <<"With [6,2] blocked and side=either, pass safely and finish on row 3 in reversed order.">>;
feedback(Reason) ->
    Reason.

%% Keep metadata and reported usage without capturing private block bodies.
-spec record_usage(atom(), atom(), term(), integer()) -> ok.
record_usage(Role, Phase, Reply, Duration) ->
    {Time, Fields} = usage(Role, Duration, Reply),
    append("usage.jsonl", Time, Fields#{role => Role, phase => Phase, duration_ms => Duration}).

%% Capture numeric usage and fixed log labels only, never block contents.
-spec usage(atom(), integer(), tuple()) -> {integer(), map()}.
usage(Role, Duration, {ok, #{model := Model, usage := Usage, stop := Stop, blocks := Blocks}}) ->
    Keys = [
        <<"input_tokens">>,
        <<"output_tokens">>,
        <<"cache_creation_input_tokens">>,
        <<"cache_read_input_tokens">>
    ],
    Counts = maps:with(Keys, Usage),
    Details = maps:get(<<"output_tokens_details">>, Usage, #{}),
    Tools = length([ok || #{<<"type">> := <<"tool_use">>} <- Blocks]),
    Fields = #{
        model => Model,
        stop => Stop,
        usage => Counts,
        tool_count => Tools,
        thinking_tokens => token_count(<<"thinking_tokens">>, Details)
    },
    Stops = [tool_use, max_tokens, end_turn, stop_sequence, refusal],
    Label = maps:get(Stop, #{atom_to_binary(S) => S || S <- Stops}, other),
    Args = [
        Role,
        Duration,
        token_count(<<"input_tokens">>, Counts),
        token_count(<<"output_tokens">>, Counts),
        Label
    ],
    Log = "~p response duration_ms=~p input_tokens=~p output_tokens=~p stop=~p",
    {adapted_navigation_app:event(info, Log, Args), Fields};
usage(Role, Duration, {error, Reason}) ->
    Fields =
        case Reason of
            {http, Status, Category} -> #{http => Status, failure => Category};
            Atom when is_atom(Atom) -> #{failure => Atom}
        end,
    Args = [Role, Duration, maps:get(failure, Fields), maps:get(http, Fields, none)],
    Log = "~p request failed duration_ms=~p reason=~p http=~p",
    {adapted_navigation_app:event(error, Log, Args), Fields}.

%% Keep unexpected provider values out of console output.
-spec token_count(binary(), term()) -> non_neg_integer() | null.
token_count(Key, Usage) when is_integer(map_get(Key, Usage)), map_get(Key, Usage) >= 0 ->
    maps:get(Key, Usage);
token_count(_, _) ->
    null.

%% Keep local evidence separate from the original provider turns.
-spec record_validation(binary() | replay, integer(), binary(), atom(), term()) -> ok.
record_validation(replay, _, _, _, _) ->
    ok;
record_validation(_, Number, SourceHash, Verdict, Result) ->
    BeamHash =
        case Result of
            {ok, #{beam_hash := Hash}} -> binary:encode_hex(Hash);
            _ -> null
        end,
    append("validation.jsonl", erlang:system_time(millisecond), #{
        attempt => Number,
        source_hash => SourceHash,
        verdict => Verdict,
        beam_hash => BeamHash
    }).

%% Write only fields explicitly selected by each Live capture.
-spec append(string(), integer(), map()) -> ok.
append(Name, Time, Fields) ->
    File = filename:join([os:getenv("RUN"), "tests", "live", Name]),
    ok = filelib:ensure_dir(File),
    Line = json:encode(Fields#{at => adapted_navigation_app:utc(Time)}),
    ok = file:write_file(File, [Line, 10], [append]).
