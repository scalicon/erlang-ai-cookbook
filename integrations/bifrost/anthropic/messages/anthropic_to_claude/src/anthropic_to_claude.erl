%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_to_claude).

-moduledoc "Send one buffered Messages request through Bifrost to Anthropic Claude.".

-export([main/0]).

-type exception_class() :: error | exit | throw.
-type result() ::
    {ok, binary()}
    | {error,
        binary()
        | invalid_message
        | {http_error, map()}
        | {exception, exception_class()}
        | term()}.
-type cleanup_result() :: ok | {error, {exception, exception_class()}}.

-doc "Run the one-shot application and exit with its request status.".
-spec main() -> no_return().
main() ->
    io:setopts(standard_io, [{encoding, unicode}]),
    Model = list_to_binary(os:getenv("BIFROST_MODEL")),
    case application:ensure_all_started(anthropic_to_claude) of
        {ok, _} ->
            report(Model, complete(Model));
        {error, _} ->
            io:format(standard_error, "Could not start anthropic_to_claude.~n", []),
            halt(1)
    end.

-spec complete(binary()) -> {result(), cleanup_result()}.
complete(Model) ->
    Options = #{
        base_url => "https://scalicon-bifrost-ai-gateway:8080/anthropic",
        api_key => "local-bifrost-demo",
        cacertfile => "/run/bifrost/ca.pem",
        max_retries => 0,
        recv_timeout => 30000
    },
    case anthropic_client:new(Options) of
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

-spec close(anthropic_client:client()) -> cleanup_result().
close(Client) ->
    try
        anthropic_client:close(Client),
        ok
    catch
        Class:_ -> {error, {exception, Class}}
    end.

-spec request(anthropic_client:client(), binary()) -> result().
request(Client, Model) ->
    Params = #{
        model => <<"claude-live/", Model/binary>>,
        max_tokens => 128,
        messages => [
            #{
                role => <<"user">>,
                content => <<
                    "Greet the Erlang crew like a cheerful pirate. "
                    "Reply in English in one short sentence, without Markdown."
                >>
            }
        ]
    },
    case anthropic_client_messages:create(Client, Params) of
        {ok, Message} when is_map(Message) ->
            report_metadata(Message),
            text(Message);
        {ok, _} ->
            {error, invalid_message};
        {error, _} = Error ->
            Error
    end.

-spec report_metadata(map()) -> ok.
report_metadata(Message) ->
    Fields = maps:with([<<"id">>, <<"model">>, <<"stop_reason">>, <<"usage">>], Message),
    io:format("Message metadata: ~0p~n", [Fields]).

-spec text(map()) -> result().
text(#{<<"content">> := Content}) when is_list(Content) ->
    case string:trim(iolist_to_binary([T || #{<<"type">> := <<"text">>, <<"text">> := T} <- Content])) of
        <<>> -> {error, invalid_message};
        Text -> {ok, Text}
    end;
text(_) ->
    {error, invalid_message}.

-spec report(binary(), {result(), cleanup_result()}) -> no_return().
report(Model, {{ok, Text}, ok}) ->
    io:format("Anthropic Claude response (~ts):~n~ts~n", [Model, Text]),
    halt(0);
report(_, {Outcome, Cleanup}) ->
    report_request(Outcome),
    report_cleanup(Cleanup),
    halt(1).

-spec report_request(result()) -> ok.
report_request({ok, _}) ->
    ok;
report_request({error, invalid_message}) ->
    io:format(standard_error, "Bifrost returned no Messages text.~n", []);
report_request({error, {exception, Class}}) ->
    io:format(standard_error, "Bifrost request raised an exception (~p).~n", [Class]);
report_request({error, {http_error, #{status := Status} = Error}}) ->
    io:format(standard_error, "Bifrost request failed (HTTP status ~p, request ID ~p).~n", [
        Status, maps:get(request_id, Error, undefined)
    ]);
report_request({error, Reason}) ->
    io:format(standard_error, "Bifrost request failed (~p).~n", [Reason]).

-spec report_cleanup(cleanup_result()) -> ok.
report_cleanup(ok) ->
    ok;
report_cleanup({error, {exception, Class}}) ->
    io:format(standard_error, "Client close raised an exception (~p).~n", [Class]).
