%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(chat).

-moduledoc """
One turn of a conversation with Claude, and the only place that calls the Anthropic SDK.

The Messages API is stateless, so every request carries the whole conversation.
The caller keeps the history returned by `send/2` and passes it with the next
message.

The SDK itself reads `ANTHROPIC_API_KEY`. The model, `max_tokens` and
`recv_timeout` come from the `chat` application environment.
""".

-export([send/2]).

-type history() :: [#{role := binary(), content := binary() | [map()]}].

-doc """
Sends `Message` together with `History` and returns the answer.

`complete` means that the whole answer was received, `truncated` that it was cut
off at `max_tokens`. The returned history includes the message and the answer.
On an error the caller's history stays valid and does not contain the message.
""".
-spec send(Message :: binary(), History :: history()) ->
    {ok, complete | truncated, binary(), history()} | {error, term()}.
send(Message, History) ->
    Messages = History ++ [#{role => <<"user">>, content => Message}],
    answer(request(anthropic_client:new(#{recv_timeout => env(recv_timeout)}), Messages), Messages).

%% ================================
%% Internal functions
%% ================================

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

answer({ok, #{<<"content">> := Content, <<"stop_reason">> := StopReason}}, Messages) ->
    add_answer(text(Content), Content, StopReason, Messages);
answer({ok, Other}, _) ->
    {error, {unexpected_response, Other}};
%% Drop response headers: the status and the error body explain the failure.
answer({error, {http_error, #{status := Status, body := Body}}}, _) ->
    {error, {http_error, Status, Body}};
answer({error, _} = Error, _) ->
    Error.

%% The API rejects a history with an empty assistant message.
add_answer(<<>>, _, StopReason, _) ->
    {error, {empty_answer, StopReason}};
add_answer(Text, Content, StopReason, Messages) ->
    History = Messages ++ [#{role => <<"assistant">>, content => Content}],
    {ok, completeness(StopReason), Text, History}.

completeness(<<"max_tokens">>) -> truncated;
completeness(_) -> complete.

text(Content) ->
    iolist_to_binary([Text || #{<<"type">> := <<"text">>, <<"text">> := Text} <- Content]).

env(Key) ->
    {ok, Value} = application:get_env(chat, Key),
    Value.
