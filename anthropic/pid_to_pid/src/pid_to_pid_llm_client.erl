%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(pid_to_pid_llm_client).

-moduledoc """
The only place that calls the Anthropic SDK.

The Messages API is stateless, so every request carries the whole history of one
chat. The SDK itself reads `ANTHROPIC_API_KEY`. The model, `effort`, `max_tokens`
and `recv_timeout` come from the `pid_to_pid` application environment.
""".

-export([chat/3]).

-export_type([history/0]).

-type history() :: [#{role := binary(), content := binary() | [map()]}].

-doc """
Sends `Message` with the system prompt and the history of the chat.

Returns the text of the answer and the history with the message and the answer
added. An answer without text is an error, because the API rejects a history with
an empty assistant message.
""".
-spec chat(System :: binary(), Message :: binary(), History :: history()) ->
    {ok, Text :: binary(), history()} | {error, term()}.
chat(System, Message, History) ->
    Messages = History ++ [#{role => <<"user">>, content => Message}],
    Client = anthropic_client:new(#{recv_timeout => env(recv_timeout)}),
    answer(request(Client, System, Messages), Messages).

%% ================================
%% Internal functions
%% ================================

-doc "Sends the chat to the Messages API and closes the client, also after a failure.".
-spec request(
    NewClient :: {ok, anthropic_client:client()} | {error, term()},
    System :: binary(),
    Messages :: history()
) ->
    {ok, map()} | {error, term()}.
request({ok, Client}, System, Messages) ->
    try
        anthropic_client_messages:create(Client, #{
            model => env(model),
            max_tokens => env(max_tokens),
            output_config => #{effort => env(effort)},
            system => System,
            messages => Messages
        })
    after
        anthropic_client:close(Client)
    end;
request({error, _} = Error, _, _) ->
    Error.

-doc """
Turns the response of the API into the result of `chat/3`.

An HTTP error keeps the status and the body, which explain the failure, and
drops the response headers.
""".
-spec answer(Response :: {ok, map()} | {error, term()}, Messages :: history()) ->
    {ok, Text :: binary(), history()} | {error, term()}.
answer({ok, #{<<"content">> := Content, <<"stop_reason">> := StopReason}}, Messages) ->
    add_answer(text(Content), Content, StopReason, Messages);
answer({error, {http_error, #{status := Status, body := Body}}}, _) ->
    {error, {http_error, Status, Body}};
answer({error, _} = Error, _) ->
    Error.

-doc """
Adds the answer to the history with all its content blocks, or returns an error
with the stop reason when the answer has no text.
""".
-spec add_answer(
    Text :: binary(), Content :: [map()], StopReason :: binary(), Messages :: history()
) ->
    {ok, Text :: binary(), history()} | {error, {empty_answer, StopReason :: binary()}}.
add_answer(<<>>, _, StopReason, _) ->
    {error, {empty_answer, StopReason}};
add_answer(Text, Content, _, Messages) ->
    {ok, Text, Messages ++ [#{role => <<"assistant">>, content => Content}]}.

-doc "Joins the text blocks of the answer and trims the whitespace around the text.".
-spec text(Content :: [map()]) -> binary().
text(Content) ->
    string:trim(
        iolist_to_binary([Text || #{<<"type">> := <<"text">>, <<"text">> := Text} <- Content])
    ).

-doc "Returns a setting from the application environment.".
-spec env(Key :: model | effort | max_tokens | recv_timeout) -> term().
env(Key) ->
    {ok, Value} = application:get_env(pid_to_pid, Key),
    Value.
