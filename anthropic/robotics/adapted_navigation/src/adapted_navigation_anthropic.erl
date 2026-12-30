%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(adapted_navigation_anthropic).
-moduledoc "Messages boundary with a caller-owned workflow permit.".
-export([request/4, test_request/4]).

-ifdef(TEST).
-export([read_stream/2]).
-endif.

-doc "Read credentials only for an admitted Live turn.".
-spec request(reference(), atom(), map(), binary()) -> term().
request(Permit, Role, Params, Model) ->
    case gen_server:call(adapted_navigation_code_manager, {consume, Permit, Role, self()}) of
        {granted, Remaining} ->
            send(Role, Params, Model, #{remaining => Remaining, permit => Permit});
        _ ->
            {error, closed}
    end.

-doc "Exercise the actual SDK through a supplied test transport.".
-spec test_request(atom(), map(), binary(), map()) -> term().
test_request(Role, Params, Model, #{start := _, cancel := _, await_cleanup := _} = Transport) ->
    send(Role, Params, Model, #{transport => Transport, api_key => "synthetic"}).

%% Own a client per call and close on all response paths.
-spec send(atom(), map(), binary(), map()) -> term().
send(Role, Params, Model, Options) ->
    {Tokens, Timeout} = limits(Role),
    Total = min(Timeout, maps:get(remaining, Options, Timeout)),
    Config = (maps:without([remaining, permit], Options))#{
        max_retries => 0,
        recv_timeout => Total,
        timeout => #{total_ms => Total}
    },
    try anthropic_client:new(Config) of
        {ok, Client} ->
            try
                Body = Params#{model => Model, max_tokens => Tokens},
                normalize(dispatch(Role, Client, Body, Options))
            catch
                _:_ -> {error, request_failed}
            after
                anthropic_client:close(Client)
            end;
        _ ->
            {error, configuration}
    catch
        _:_ -> {error, configuration}
    end.

%% Injected buffered transports cannot open SDK streams.
-spec dispatch(atom(), term(), map(), map()) -> term().
dispatch(adapted_navigation_coder, Client, Body, #{permit := Token}) ->
    case anthropic_client_messages:stream(Client, Body) of
        {ok, Stream} ->
            read_stream(Stream, fun(Source) ->
                gen_server:cast(adapted_navigation_code_manager, {preview, Token, self(), Source})
            end);
        Error ->
            Error
    end;
dispatch(_, Client, Body, _) ->
    anthropic_client_messages:create(Client, Body).

%% Only the completed SDK message may enter the application contract.
-spec read_stream(term(), fun((binary()) -> term())) -> term().
read_stream(Stream, Publish) ->
    try
        collect(Stream, Publish, undefined, undefined)
    after
        anthropic_message_stream:close(Stream)
    end.

%% Select only the candidate tool. Never forward raw events or reasoning.
-spec collect(
    term(), fun((binary()) -> term()), non_neg_integer() | undefined, integer() | undefined
) -> term().
collect(Stream, Publish, Index, Last) ->
    case anthropic_message_stream:next(Stream) of
        {ok,
            #{
                <<"type">> := <<"content_block_start">>,
                <<"index">> := Position,
                <<"content_block">> := #{
                    <<"type">> := <<"tool_use">>, <<"name">> := <<"submit_candidate">>
                }
            },
            Next} ->
            collect(Next, Publish, Position, undefined);
        {ok, #{type := input_json, index := Index, snapshot := Bytes}, Next} when
            is_integer(Index), byte_size(Bytes) =< 98304
        ->
            Now = erlang:monotonic_time(millisecond),
            case Last =:= undefined orelse Now - Last >= 100 of
                true ->
                    preview(Bytes, Publish),
                    collect(Next, Publish, Index, Now);
                false ->
                    collect(Next, Publish, Index, Last)
            end;
        {ok, _, Next} ->
            collect(Next, Publish, Index, Last);
        eos ->
            anthropic_message_stream:get_final_message(Stream);
        Error ->
            Error
    end.

%% Incomplete JSON is display-only and never persisted.
-spec preview(binary(), fun((binary()) -> term())) -> ok.
preview(Bytes, Publish) ->
    case anthropic_partial_json:decode(Bytes, trailing_strings, 98304) of
        {ok, #{<<"source">> := Source} = Input} when
            map_size(Input) =:= 1,
            is_binary(Source),
            byte_size(Source) > 0,
            byte_size(Source) =< 16384
        ->
            Publish(Source),
            ok;
        _ ->
            ok
    end.

%% Limit each SDK request independently of the workflow deadline.
-spec limits(atom()) -> {pos_integer(), pos_integer()}.
limits(adapted_navigation_coordinator) ->
    application:get_env(adapted_navigation, coordinator_limits, {1024, 45000});
limits(adapted_navigation_coder) ->
    application:get_env(adapted_navigation, coder_limits, {16384, 120000});
limits(adapted_navigation_reviewer) ->
    application:get_env(adapted_navigation, reviewer_limits, {4096, 60000}).

%% Discard transport metadata and free-form errors.
-spec normalize(term()) -> term().
normalize(
    {ok,
        #{
            <<"id">> := Id,
            <<"usage">> := Usage,
            <<"stop_reason">> := Reason,
            <<"content">> := Content
        } = Response}
) ->
    {ok, #{
        model => maps:get(<<"model">>, Response, null),
        id => Id,
        usage => Usage,
        stop => Reason,
        blocks => Content
    }};
normalize({error, {http_error, #{status := Status} = Details}}) when
    is_integer(Status), Status >= 400, Status < 600
->
    {error, {http, Status, category(maps:get(body, Details, undefined))}};
normalize({error, Reason}) when
    Reason =:= timeout;
    Reason =:= nxdomain;
    Reason =:= econnrefused;
    Reason =:= closed
->
    {error, Reason};
normalize({error, {invalid_response, _}}) ->
    {error, invalid_response};
normalize({error, {invalid_option, _}}) ->
    {error, invalid_option};
normalize(_) ->
    {error, request_failed}.

%% Map only known rejection classes to safe labels, discarding all free text.
-spec category(term()) -> atom().
category(#{<<"error">> := #{<<"message">> := Message}}) when is_binary(Message) ->
    Normal = string:lowercase(Message),
    Markers = [
        {<<"tool_choice">>, tool_choice},
        {<<"credit balance">>, credits},
        {<<"spend limit">>, spend_limit},
        {<<"rate limit">>, rate_limit},
        {<<"max_tokens">>, max_tokens},
        {<<"input_schema">>, schema},
        {<<"model">>, model},
        {<<"authenticat">>, authentication},
        {<<"permission">>, permission},
        {<<"tools">>, tools}
    ],
    case [Label || {Pattern, Label} <- Markers, binary:match(Normal, Pattern) =/= nomatch] of
        [First | _] -> First;
        [] -> provider
    end;
category(_) ->
    provider.
