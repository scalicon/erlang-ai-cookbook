%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(openai_to_openai).

-moduledoc "Send one buffered Chat Completions request through Bifrost to OpenAI.".

-export([main/0]).

-type exception_class() :: error | exit | throw.
-type result() ::
    {ok, binary()} | {error, openai:error() | invalid_completion | {exception, exception_class()}}.
-type cleanup_result() :: ok | {error, openai:error() | {exception, exception_class()}}.

-doc "Run the one-shot application and exit with its request status.".
-spec main() -> no_return().
main() ->
    io:setopts(standard_io, [{encoding, unicode}]),
    Model = list_to_binary(os:getenv("BIFROST_MODEL")),
    case application:ensure_all_started(openai_to_openai) of
        {ok, _} ->
            report(Model, complete(Model));
        {error, _} ->
            io:format(standard_error, "Could not start openai_to_openai.~n", []),
            halt(1)
    end.

-spec complete(binary()) -> {result(), cleanup_result()}.
complete(Model) ->
    Options = #{
        base_url => <<"https://scalicon-bifrost-ai-gateway:8080/openai">>,
        api_key => <<"local-bifrost-demo">>,
        trust_env => false,
        follow_redirects => false,
        tls => #{cacertfile => <<"/run/bifrost/ca.pem">>},
        max_retries => 0,
        total_timeout_ms => 30000
    },
    case openai:new(Options) of
        {ok, Client} ->
            Outcome =
                try
                    request(Client, Model)
                catch
                    Class:_ -> {error, {exception, Class}}
                end,
            {Outcome, close(Client)};
        {error, _} = Error ->
            {Error, ok}
    end.

-spec close(openai:client()) -> cleanup_result().
close(Client) ->
    try
        openai:close(Client)
    catch
        Class:_ -> {error, {exception, Class}}
    end.

-spec request(openai:client(), binary()) -> result().
request(Client, Model) ->
    Params = #{
        model => <<"openai-live/", Model/binary>>,
        messages => [
            #{
                <<"role">> => <<"user">>,
                <<"content">> => <<
                    "Greet the Erlang crew like a cheerful pirate. "
                    "Reply in English in one short sentence, without Markdown."
                >>
            }
        ],
        max_completion_tokens => 128,
        reasoning_effort => <<"none">>,
        store => false
    },
    case openai_chat_completions:create(Client, Params) of
        {ok, Response} when is_map(Response) ->
            Data = openai_response:to_map(Response),
            report_metadata(Response, Data),
            text(Data);
        {ok, _} ->
            {error, invalid_completion};
        {error, _} = Error ->
            Error
    end.

-spec report_metadata(openai_response:response(), term()) -> ok.
report_metadata(Response, Data) when is_map(Data) ->
    Meta = openai_response:metadata(Response),
    Fields = maps:with([<<"id">>, <<"model">>, <<"usage">>], Data),
    Transport = maps:with([status, request_id], Meta),
    ProviderRequestID = proplists:get_value(<<"request-id">>, maps:get(headers, Meta, [])),
    io:format("Completion metadata: ~0p~n", [
        Fields#{
            transport => Transport, provider_request_id => ProviderRequestID
        }
    ]);
report_metadata(_, _) ->
    ok.

-spec text(map()) -> result().
text(#{<<"choices">> := [#{<<"message">> := #{<<"content">> := Text}} | _]}) when
    is_binary(Text)
->
    case string:trim(Text) of
        <<>> -> {error, invalid_completion};
        Content -> {ok, Content}
    end;
text(_) ->
    {error, invalid_completion}.

-spec report(binary(), {result(), cleanup_result()}) -> no_return().
report(Model, {{ok, Text}, ok}) ->
    io:format("OpenAI response (~ts):~n~ts~n", [Model, Text]),
    halt(0);
report(_, {Outcome, Cleanup}) ->
    report_request(Outcome),
    report_cleanup(Cleanup),
    halt(1).

-spec report_request(result()) -> ok.
report_request({ok, _}) ->
    ok;
report_request({error, invalid_completion}) ->
    io:format(standard_error, "Bifrost returned no Chat Completions text.~n", []);
report_request({error, {exception, Class}}) ->
    io:format(standard_error, "Bifrost request raised an exception (~p).~n", [Class]);
report_request({error, #{kind := Kind} = Error}) ->
    io:format(standard_error, "Bifrost request failed (~p, HTTP status ~p, request ID ~p).~n", [
        Kind, maps:get(status, Error, undefined), maps:get(request_id, Error, undefined)
    ]).

-spec report_cleanup(cleanup_result()) -> ok.
report_cleanup(ok) ->
    ok;
report_cleanup({error, #{kind := Kind}}) ->
    io:format(standard_error, "Client close failed (~p).~n", [Kind]);
report_cleanup({error, {exception, Class}}) ->
    io:format(standard_error, "Client close raised an exception (~p).~n", [Class]).
