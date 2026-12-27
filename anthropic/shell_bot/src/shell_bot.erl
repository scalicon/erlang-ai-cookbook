%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(shell_bot).

-moduledoc """
One turn of a conversation with Claude, and the only place that calls the Anthropic SDK.

The Messages API is stateless, so every request carries the whole conversation.
The caller keeps the history returned by `send/2` and passes it with the next
message.

The SDK itself reads `ANTHROPIC_API_KEY`. The model, `max_tokens` and
`recv_timeout` come from the `shell_bot` application environment.
""".

-export([send/2]).

-type history() :: [#{role := binary(), content := binary() | [map()]}].

-type completeness() :: complete | truncated.

-doc """
Sends `Message` together with `History` and returns the answer.

`complete` means that the whole answer was received, `truncated` that it was cut
off at `max_tokens`. The returned history includes the message and the answer.
On an error the caller's history stays valid and does not contain the message.
""".
-spec send(Message :: binary(), History :: history()) ->
    {ok, completeness(), binary(), history()} | {error, term()}.
send(Message, History) ->
    Messages = History ++ [#{role => <<"user">>, content => Message}],
    answer(request(anthropic_client:new(#{recv_timeout => env(recv_timeout)}), Messages), Messages).

%% ================================
%% Internal functions
%% ================================

-doc "Sends the conversation to the Messages API and closes the client, also after a failure.".
-spec request(
    NewClient :: {ok, anthropic_client:client()} | {error, term()}, Messages :: history()
) ->
    {ok, term()} | {error, term()}.
request({ok, Client}, Messages) ->
    try
        anthropic_client_messages:create(Client, #{
            model => env(model),
            max_tokens => env(max_tokens),
            messages => Messages
        })
    after
        anthropic_client:close(Client)
    end;
request({error, _} = Error, _) ->
    Error.

-doc """
Turns the response of the API into the result of `send/2`.

An HTTP error keeps the status and the body, which explain the failure, and
drops the response headers.
""".
-spec answer(Response :: {ok, term()} | {error, term()}, Messages :: history()) ->
    {ok, completeness(), binary(), history()} | {error, term()}.
answer({ok, #{<<"content">> := Content, <<"stop_reason">> := StopReason}}, Messages) ->
    add_answer(text(Content), Content, StopReason, Messages);
answer({ok, Other}, _) ->
    {error, {unexpected_response, Other}};
answer({error, {http_error, #{status := Status, body := Body}}}, _) ->
    {error, {http_error, Status, Body}};
answer({error, _} = Error, _) ->
    Error.

-doc """
Adds the answer to the conversation.

An answer without text is an error, because the API rejects a history with an
empty assistant message.
""".
-spec add_answer(
    Text :: binary(), Content :: [map()], StopReason :: binary(), Messages :: history()
) ->
    {ok, completeness(), binary(), history()} | {error, {empty_answer, binary()}}.
add_answer(<<>>, _, StopReason, _) ->
    {error, {empty_answer, StopReason}};
add_answer(Text, Content, StopReason, Messages) ->
    History = Messages ++ [#{role => <<"assistant">>, content => Content}],
    {ok, completeness(StopReason), Text, History}.

-doc "Tells from the stop reason whether the answer was cut off at `max_tokens`.".
-spec completeness(StopReason :: binary()) -> completeness().
completeness(<<"max_tokens">>) -> truncated;
completeness(_) -> complete.

-doc "Joins the text blocks of the answer and skips the blocks of other types.".
-spec text(Content :: [map()]) -> binary().
text(Content) ->
    iolist_to_binary([Text || #{<<"type">> := <<"text">>, <<"text">> := Text} <- Content]).

-doc "Returns a setting from the application environment.".
-spec env(Key :: model | max_tokens | recv_timeout) -> term().
env(Key) ->
    {ok, Value} = application:get_env(shell_bot, Key),
    Value.
