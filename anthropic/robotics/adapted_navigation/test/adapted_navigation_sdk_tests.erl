%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(adapted_navigation_sdk_tests).
-moduledoc "Synthetic negative Messages transport checks.".

-include_lib("eunit/include/eunit.hrl").

%% Reassemble two existing captures without changing any source or approval.
-spec captured_edits_test() -> ok.
captured_edits_test() ->
    {ok, Base} = file:read_file("/app/src/adapted_navigation_motion.erl"),
    Read = fun(Folder) ->
        {ok, Bytes} = file:read_file(
            "/app/test/fixtures/historical/" ++ Folder ++ "/02/adapted_navigation_motion.erl.txt"
        ),
        Bytes
    end,
    Learn = Read("learn"),
    Repair = Read("self_heal"),
    {Prefix, []} = Initial = adapted_navigation_agent:editable(Base),
    Size = byte_size(Prefix),
    <<Prefix:Size/binary, Body/binary>> = Learn,
    {submit_candidate, Learn, [[18, _]]} = adapted_navigation_agent:assemble(
        Initial, {submit_candidate, Body}
    ),
    {Prefix, Parts} = adapted_navigation_agent:editable(Repair),
    First = binary:join(lists:sublist(Parts, 3), <<"\n\n">>),
    Second = binary:join(lists:sublist(Parts, 6, 12), <<"\n\n">>),
    Patch = <<"%% replace 1-2\n", First/binary, "\n%% replace 5-8\n", Second/binary>>,
    ?assert(byte_size(Patch) < byte_size(Repair)),
    Active = adapted_navigation_agent:editable(Learn),
    {submit_candidate, Repair, [[18, _], [_, _]]} =
        adapted_navigation_agent:assemble(Active, {submit_candidate, Patch}),
    lists:foreach(
        fun(Invalid) ->
            ?assertEqual(
                {error, invalid_edit_range},
                adapted_navigation_agent:assemble(Active, {submit_candidate, Invalid})
            )
        end,
        [
            <<"%% replace 0-1\nx">>,
            <<"%% replace 1-500\nx">>,
            <<"%% replace 1-2\nx\n%% replace 2-3\ny">>
        ]
    ),
    Large = binary:copy(<<"x">>, 16384),
    ?assertEqual(
        {error, source_too_large},
        adapted_navigation_agent:assemble(Initial, {submit_candidate, Large})
    ).

%% Verify SDK serialization and disable automatic retries.
-spec transport_test() -> ok.
transport_test() ->
    {ok, _} = application:ensure_all_started(anthropic),
    Observer = self(),
    Start = fun(#{owner := Owner, ref := Ref, body := Bytes, url := Url}) ->
        Observer ! {sent, Url, json:decode(Bytes)},
        Owner ! {anthropic_transport, Ref, {error, timeout}},
        {ok, Ref}
    end,
    Transport = #{start => Start, cancel => fun(_) -> ok end, await_cleanup => fun(_) -> ok end},
    Params = #{messages => [#{role => <<"user">>, content => <<"Synthetic negative test">>}]},
    {error, _} = adapted_navigation_anthropic:test_request(
        adapted_navigation_coder, Params, <<"test-model">>, Transport
    ),
    receive
        {sent, Url, Body} ->
            ?assertNotEqual(nomatch, binary:match(Url, <<"/v1/messages">>)),
            ?assertEqual(16384, maps:get(<<"max_tokens">>, Body)),
            ?assertNot(maps:is_key(<<"budget">>, Body))
    after 2000 -> error(no_attempt)
    end,
    receive
        {sent, _, _} -> error(retry)
    after 100 -> ok
    end.

%% A truncated or mixed response must never produce a submission.
-spec envelope_test() -> ok.
envelope_test() ->
    Block = #{
        <<"type">> => <<"tool_use">>,
        <<"id">> => <<"negative-control">>,
        <<"name">> => <<"submit_candidate">>,
        <<"input">> => #{<<"source">> => <<"invalid">>}
    },
    Response = #{stop => <<"tool_use">>, blocks => [Block]},
    Decode = fun(Reply) ->
        adapted_navigation_agent_tools:decode(adapted_navigation_coder, drafting, Reply)
    end,
    Signed = #{<<"type">> => <<"thinking">>, <<"signature">> => <<"opaque">>},
    Redacted = #{<<"type">> => <<"redacted_thinking">>, <<"data">> => <<"opaque">>},
    Blocks = [Signed, Redacted, Block],
    ?assertEqual(
        {ok, submit_candidate, <<"negative-control">>, <<"invalid">>},
        Decode(Response#{blocks => Blocks})
    ),
    lists:foreach(
        fun(Extra) ->
            ?assertMatch({error, _}, Decode(Response#{blocks => [Extra | Blocks]}))
        end,
        [
            Block,
            #{<<"type">> => <<"text">>, <<"text">> => <<"extra">>},
            #{<<"type">> => <<"unknown">>}
        ]
    ),
    ExtraInput = Block#{<<"input">> => #{<<"source">> => <<"invalid">>, <<"extra">> => true}},
    ?assertEqual({error, invalid_fields}, Decode(Response#{blocks => [Signed, ExtraInput]})),
    ?assertEqual(
        {error, max_tokens}, Decode(Response#{blocks => Blocks, stop => <<"max_tokens">>})
    ),
    ?assertEqual({error, multiple_tools}, Decode(Response#{blocks => [Block, Block]})),
    Text = #{<<"type">> => <<"text">>, <<"text">> => <<"extra">>},
    ?assertEqual({error, unexpected_text}, Decode(Response#{blocks => [Text | Blocks]})),
    Large = Block#{<<"input">> => #{<<"source">> => binary:copy(<<"x">>, 16385)}},
    ?assertEqual({error, source_too_large}, Decode(Response#{blocks => [Large]})),
    Initial = #{role => <<"user">>, content => <<"test">>},
    #{
        messages := [
            Initial,
            #{role := <<"assistant">>, content := Blocks},
            #{
                role := <<"user">>,
                content := [#{type := <<"tool_result">>, tool_use_id := <<"negative-control">>}]
            }
        ]
    } =
        adapted_navigation_agent:params(adapted_navigation_coder, drafting, #{
            history => {[Initial], Blocks, <<"negative-control">>}, feedback => <<"invalid">>
        }),
    ?assertMatch({error, _}, Decode(Response#{stop => <<"max_tokens">>})),
    ?assertMatch({error, _}, Decode(Response#{blocks => [Block#{<<"input">> => #{}}]})),
    ?assertEqual([], adapted_navigation_agent_tools:tools(adapted_navigation_coder, approved)).

%% Never read a keyword or fallback policy as a successful capture.
-spec replay_negative_test() -> ok.
replay_negative_test() ->
    ?assertEqual(unavailable, adapted_navigation_replay:load(learn, <<"wrong base">>)),
    ?assertEqual(
        unavailable, adapted_navigation_replay:next(adapted_navigation_coder, drafting, [])
    ).

%% Test the real serialized role schemas against a synthetic HTTP 400 response.
-spec role_transport_test() -> ok.
role_transport_test() ->
    {ok, _} = application:ensure_all_started(anthropic),
    Cases = [
        {adapted_navigation_coordinator, detected, 1024},
        {adapted_navigation_coder, drafting, 16384},
        {adapted_navigation_reviewer, reviewing, 4096}
    ],
    lists:foreach(fun check_request/1, Cases).

%% Keep server diagnostics out of provider errors and assert the actual JSON.
-spec check_request(tuple()) -> ok.
check_request({Role, Phase, Limit}) ->
    Observer = self(),
    Start = fun(#{owner := Owner, ref := Ref, body := Body}) ->
        Observer ! {wire, json:decode(Body)},
        Error = json:encode(#{
            error => #{message => <<"Synthetic tool_choice rejection with private detail">>}
        }),
        Owner !
            {anthropic_transport, Ref,
                {ok, #{status => 400, headers => [], body => iolist_to_binary(Error)}}},
        {ok, Ref}
    end,
    Transport = #{start => Start, cancel => fun(_) -> ok end, await_cleanup => fun(_) -> ok end},
    Params = adapted_navigation_agent:params(Role, Phase, #{incident => capability_missing}),
    Model = <<"claude-sonnet-5-6">>,
    ?assertEqual(
        {error, {http, 400, tool_choice}},
        adapted_navigation_anthropic:test_request(Role, Params, Model, Transport)
    ),
    receive
        {wire, #{
            <<"tool_choice">> := #{<<"type">> := <<"auto">>},
            <<"output_config">> := #{<<"effort">> := <<"low">>},
            <<"tools">> := Tools,
            <<"model">> := Model,
            <<"max_tokens">> := Limit
        }} ->
            ?assert(Tools =/= []),
            lists:foreach(
                fun(Tool) ->
                    ?assertMatch(
                        #{
                            <<"strict">> := true,
                            <<"input_schema">> := #{<<"additionalProperties">> := false}
                        },
                        Tool
                    )
                end,
                Tools
            )
    after 2000 -> error(invalid_wire_request)
    end.

%% Exercise real admission without opening an SDK client or inventing a verdict.
-spec workflow_limits_test() -> ok.
workflow_limits_test() ->
    true = register(adapted_navigation_simulation, self()),
    try
        Token = make_ref(),
        Caller = {self(), make_ref()},
        Initial = #{
            gate => open,
            token => Token,
            owner => self(),
            by_role => #{},
            deadline => erlang:monotonic_time(millisecond) + 10000,
            requests => 0,
            workflow_requests => 0,
            attempts => 0,
            phase => detected
        },
        Send = fun(Role, State) ->
            adapted_navigation_code_manager:handle_call(
                {consume, Token, Role, self()}, Caller, State
            )
        end,
        Coordinator = adapted_navigation_coordinator,
        Coder = adapted_navigation_coder,
        Reviewer = adapted_navigation_reviewer,
        {reply, {granted, _}, First} = Send(Coordinator, Initial),
        Ready = maps:remove(worker, First),
        {reply, denied, Ready} = Send(Coordinator, Ready),
        lists:foreach(
            fun(Attempts) ->
                Review = Ready#{
                    phase => reviewing,
                    attempts => Attempts,
                    workflow_requests => Attempts + 1,
                    validation => passed
                },
                {reply, denied, _} = Send(Reviewer, Review#{validation => parse}),
                {reply, {granted, _}, Sent} = Send(Reviewer, Review),
                ?assertEqual(Attempts + 2, maps:get(workflow_requests, Sent)),
                Finished = maps:remove(worker, Sent),
                {reply, denied, Finished} = Send(Reviewer, Finished),
                {reply, denied, _} = Send(Coder, Finished#{phase => drafting}),
                {noreply, Closed} = adapted_navigation_code_manager:handle_cast(
                    {failed, Token}, Finished
                ),
                {reply, denied, Closed} = Send(Reviewer, Closed)
            end,
            [1, 2, 3]
        ),
        Draft = Ready#{phase => drafting, attempts => 2, workflow_requests => 3},
        {reply, {granted, _}, _} = Send(Coder, Draft),
        {reply, denied, _} = Send(Coder, Draft#{attempts => 3, workflow_requests => 4}),
        {reply, denied, _} = Send(Reviewer, Draft#{
            phase => reviewing, validation => passed, attempts => 4, workflow_requests => 5
        }),
        ok
    after
        unregister(adapted_navigation_simulation)
    end.

%% Revisions must identify the blocked regression without adding prior turns.
-spec alternate_lane_feedback_test() -> ok.
alternate_lane_feedback_test() ->
    #{messages := [#{role := <<"user">>, content := Body}]} =
        adapted_navigation_agent:params(
            adapted_navigation_coder,
            drafting,
            #{source => <<"latest">>, feedback => alternate_lane}
        ),
    #{<<"source">> := <<"latest">>, <<"feedback">> := Feedback} = json:decode(Body),
    ?assertMatch({_, _}, binary:match(Feedback, <<"[6,2]">>)),
    ?assertMatch({_, _}, binary:match(Feedback, <<"either">>)).

%% The two technical roles get identical project facts, with no unrelated chapter.
-spec shared_contract_test() -> ok.
shared_contract_test() ->
    lists:foreach(
        fun({Role, Phase}) ->
            #{system := Learn} = adapted_navigation_agent:params(Role, Phase, #{
                incident => capability_missing
            }),
            #{system := Repair} = adapted_navigation_agent:params(Role, Phase, #{
                incident => persistent_conflict
            }),
            {ok, Facts} = file:read_file("/app/priv/prompts/motion.md"),
            lists:foreach(
                fun(Field) ->
                    ?assertNotEqual(nomatch, binary:match(Learn, Field)),
                    ?assertNotEqual(nomatch, binary:match(Repair, Field))
                end,
                [Facts, <<"maps:keys/1">>, <<"maps:values/1">>]
            ),
            ?assertEqual(nomatch, binary:match(Learn, <<"[6,2] blocked">>)),
            ?assertEqual(nomatch, binary:match(Repair, <<"right_only">>)),
            ?assertEqual(nomatch, binary:match(Facts, <<"Both move right">>)),
            ?assertNotEqual(nomatch, binary:match(Facts, <<"Either may wait or yield">>)),
            ?assertNotEqual(nomatch, binary:match(Repair, <<"any safe route">>)),
            ?assertNotEqual(nomatch, binary:match(Repair, <<"[6,2] blocked">>))
        end,
        [{adapted_navigation_coder, drafting}, {adapted_navigation_reviewer, reviewing}]
    ).

%% Exercise negative review routing without providing an approval or calling the SDK.
-spec reviewer_changes_test() -> ok.
reviewer_changes_test() ->
    true = register(adapted_navigation_simulation, self()),
    try
        Caller = {self(), make_ref()},
        Token = make_ref(),
        Call = fun(Request, State) ->
            adapted_navigation_code_manager:handle_call(Request, Caller, State)
        end,
        Review = #{
            token => Token,
            gate => open,
            owner => self(),
            validation => passed,
            by_role => #{},
            phase => reviewing,
            attempts => 1,
            workflow_requests => 3,
            requests => 3,
            stages => [],
            deadline => erlang:monotonic_time(millisecond) + 10000
        },
        Changes = {changes, Token, <<"Occupied cell">>},
        {reply, revise, Feedback} = Call(Changes, Review),
        ?assertMatch(#{review_note := <<"Occupied cell">>, validation := null}, Feedback),
        {reply, ok, Draft} = Call({stage, Token, drafting}, Feedback),
        {reply, {granted, _}, Sent} = Call(
            {consume, Token, adapted_navigation_coder, self()}, Draft
        ),
        Validate = maps:remove(worker, Sent#{phase => validating}),
        {reply, stop, #{gate := closed}} = Call({validation, Token, 2, occupied_cell}, Validate),
        {reply, stop, #{gate := closed}} = Call({validation, Token, 2, worker_start}, Validate),
        {reply, ok, Checked} = Call({validation, Token, 2, passed}, Validate),
        {reply, ok, Ready} = Call({stage, Token, reviewing}, Checked),
        {reply, {granted, _}, Last} = Call(
            {consume, Token, adapted_navigation_reviewer, self()}, Ready
        ),
        ?assertEqual(5, maps:get(workflow_requests, Last)),
        lists:foreach(
            fun(State) ->
                {reply, stop, Closed} = Call(Changes, State),
                ?assertMatch(#{gate := closed, failure := <<"Reviewer: Occupied cell">>}, Closed),
                {reply, denied, _} = Call(
                    {consume, Token, adapted_navigation_coder, self()}, Closed
                )
            end,
            [
                maps:remove(worker, Last),
                Review#{attempts => 2, workflow_requests => 4},
                Review#{requests => 19}
            ]
        ),
        {reply, denied, _} = Call({consume, Token, adapted_navigation_reviewer, self()}, Ready#{
            requests => 20
        }),
        ok
    after
        unregister(adapted_navigation_simulation)
    end.

%% A malformed response closes the current workflow without another paid turn.
-spec coder_error_test() -> ok.
coder_error_test() ->
    Token = make_ref(),
    State = #{token => Token, gate => open, phase => drafting},
    {noreply, Closed} = adapted_navigation_code_manager:handle_cast(
        {coder_error, Token, source_too_large}, State
    ),
    ?assertMatch(#{gate := closed, failure := <<"Coder: source_too_large">>}, Closed),
    ?assertNot(maps:is_key(token, Closed)).

%% A missing verdict or byte-identical resubmission must never authorize another turn.
-spec stop_review_test() -> ok.
stop_review_test() ->
    Token = make_ref(),
    State = #{token => Token, gate => open, phase => reviewing},
    lists:foreach(
        fun(Reason) ->
            {noreply, Closed} = adapted_navigation_code_manager:handle_cast({Reason, Token}, State),
            ?assertMatch(#{gate := closed, failure := <<_, _/binary>>}, Closed),
            ?assertNot(maps:is_key(token, Closed))
        end,
        [unchanged, review_invalid]
    ).

%% A cut-off tool input may be displayed but cannot become a candidate.
-spec interrupted_stream_test() -> ok.
interrupted_stream_test() ->
    Publish = fun(Source) -> self() ! {preview, Source} end,
    ?assertMatch({error, _}, stream_input(<<"{\"source\":\"broken\\ncode">>, [], Publish)),
    receive
        {preview, Source} -> ?assertEqual(<<"broken\ncode">>, Source)
    after 0 -> error(no_preview)
    end.

%% Reframe a captured module as local SSE and verify the SDK preserves every byte.
-spec completed_stream_test() -> ok.
completed_stream_test() ->
    {ok, Source} = file:read_file(
        "/app/test/fixtures/replay/learn/01/adapted_navigation_motion.erl.txt"
    ),
    Input = iolist_to_binary(json:encode(#{source => Source})),
    End = [
        #{type => <<"content_block_stop">>, index => 0},
        #{
            type => <<"message_delta">>,
            delta => #{stop_reason => <<"tool_use">>, stop_sequence => null},
            usage => #{output_tokens => 1}
        },
        #{type => <<"message_stop">>}
    ],
    {ok, #{<<"content">> := [#{<<"input">> := Result}]}} = stream_input(Input, End, fun(_) -> ok end),
    ?assertEqual(Source, maps:get(<<"source">>, Result)).

-spec stream_input(binary(), [map()], fun((binary()) -> term())) -> term().
stream_input(Input, End, Publish) ->
    Events = [
        #{
            type => <<"message_start">>,
            message => #{
                id => <<"test">>,
                role => <<"assistant">>,
                type => <<"message">>,
                model => <<"test">>,
                content => [],
                usage => #{input_tokens => 1, output_tokens => 0}
            }
        },
        #{
            type => <<"content_block_start">>,
            index => 0,
            content_block => #{
                type => <<"tool_use">>,
                name => <<"submit_candidate">>,
                id => <<"test">>,
                input => #{}
            }
        },
        #{
            type => <<"content_block_delta">>,
            index => 0,
            delta => #{
                type => <<"input_json_delta">>, partial_json => Input
            }
        }
    ],
    Bytes = iolist_to_binary([
        ["event: ", maps:get(type, Event), "\ndata: ", json:encode(Event), "\n\n"]
     || Event <- Events ++ End
    ]),
    Raw = anthropic_stream:from_bytes(Bytes, #{hook => disabled, ref => make_ref()}),
    Stream = anthropic_message_stream:new(Raw),
    adapted_navigation_anthropic:read_stream(Stream, Publish).

%% Exercise private Live writers without credentials, networking or production run files.
-spec artifact_clock_test() -> ok.
artifact_clock_test() ->
    ?assertEqual(<<"2026-12-29T17:49:42.737Z">>, adapted_navigation_app:utc(1798566582737)),
    Original = os:getenv("RUN"),
    Root = filename:join([
        Original, "tmp", "clock-" ++ integer_to_list(erlang:unique_integer([positive]))
    ]),
    ok = file:make_dir(Root),
    try
        true = os:putenv("RUN", Root),
        {ok, Bytes} = file:read_file("/app/test/fixtures/replay/learn/turns.json"),
        [#{<<"block">> := Block} | _] = json:decode(Bytes),
        Role = adapted_navigation_coordinator,
        Response = #{
            model => <<"test">>,
            stop => <<"tool_use">>,
            blocks => [Block],
            usage => #{<<"input_tokens">> => 567, <<"output_tokens">> => 79}
        },
        ok = adapted_navigation_agent:record_usage(Role, detected, {ok, Response}, 1780),
        Message = maps:get(<<"message">>, maps:get(<<"input">>, Block)),
        ok = adapted_navigation_agent:capture(
            Role, detected, request_implementation, maps:get(<<"id">>, Block), Message
        ),
        ok = adapted_navigation_agent:record_validation(
            <<"test">>, 1, <<"test">>, parse, {error, parse}
        ),
        [Usage, Turn, Validation] = [
            begin
                {ok, Line} = file:read_file(
                    filename:join([Root, "tests", "live", Name ++ ".jsonl"])
                ),
                #{<<"at">> := Stamp} = Record = json:decode(Line),
                Millis = calendar:rfc3339_to_system_time(binary_to_list(Stamp), [
                    {unit, millisecond}
                ]),
                ?assertEqual(Stamp, adapted_navigation_app:utc(Millis)),
                Record
            end
         || Name <- ["usage", "turns", "validation"]
        ],
        ?assertEqual(1780, maps:get(<<"duration_ms">>, Usage)),
        ?assertEqual(Message, maps:get(<<"value">>, Turn)),
        ?assertEqual(<<"parse">>, maps:get(<<"verdict">>, Validation))
    after
        os:putenv("RUN", Original),
        file:del_dir_r(Root)
    end.
