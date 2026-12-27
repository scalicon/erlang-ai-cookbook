%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(stream_chat).

-moduledoc """
One streamed turn of a conversation with Claude, and the only place that calls the Anthropic SDK.

The answer arrives as a stream of events. Every fragment of text is handed to
the caller at once, and the SDK collects the events into the complete message.

The Messages API is stateless, so every request carries the whole conversation.
The caller keeps the history returned by `send/3` and passes it with the next
message.

The SDK itself reads `ANTHROPIC_API_KEY`. The model, `max_tokens` and
`recv_timeout` come from the `stream_chat` application environment.
""".

-export([send/3]).

-type history() :: [#{role := binary(), content := binary() | [map()]}].

-type print() :: fun((Text :: binary()) -> term()).

-doc """
Sends `Message` together with `History` and calls `Print` with every fragment of the answer.

Returns when the answer has ended. `complete` means that the whole answer was
received, `truncated` that it was cut off at `max_tokens`. The returned history
includes the message and the answer.

An error can also come after some fragments were printed. The caller's history
stays valid and does not contain the message.
""".
-spec send(Message :: binary(), History :: history(), Print :: print()) ->
    {ok, complete | truncated, history()} | {error, term()}.
send(Message, History, Print) ->
    Messages = History ++ [#{role => <<"user">>, content => Message}],
    Client = anthropic_client:new(#{recv_timeout => env(recv_timeout)}),
    answer(request(Client, Messages, Print), Messages).

%% ================================
%% Internal functions
%% ================================

request({ok, Client}, Messages, Print) ->
    try
        read_answer(open_stream(Client, Messages), Print)
    after
        anthropic_client:close(Client)
    end;
request({error, _} = Error, _, _) ->
    Error.

open_stream(Client, Messages) ->
    anthropic_client_messages:stream(Client, #{
        model => env(model),
        max_tokens => env(max_tokens),
        messages => Messages
    }).

read_answer({ok, Stream}, Print) ->
    try
        read_events(Stream, Print)
    after
        anthropic_message_stream:close(Stream)
    end;
read_answer({error, _} = Error, _) ->
    Error.

read_events(Stream, Print) ->
    handle_event(anthropic_message_stream:next(Stream), Stream, Print).

handle_event({ok, #{type := text, text := Text}, NextStream}, _, Print) ->
    Print(Text),
    read_events(NextStream, Print);
handle_event({ok, _, NextStream}, _, Print) ->
    read_events(NextStream, Print);
handle_event(eos, Stream, _) ->
    anthropic_message_stream:get_final_message(Stream);
handle_event({error, _} = Error, _, _) ->
    Error.

answer({ok, #{<<"content">> := Content, <<"stop_reason">> := StopReason}}, Messages) ->
    add_answer(has_text(Content), Content, StopReason, Messages);
%% Drop response headers: the status and the error body explain the failure.
answer({error, {http_error, #{status := Status, body := Body}}}, _) ->
    {error, {http_error, Status, Body}};
%% Drop the unfinished message: its text is already printed.
answer({error, {incomplete_message, _}}, _) ->
    {error, incomplete_message};
answer({error, _} = Error, _) ->
    Error.

%% The API rejects a history with an empty assistant message.
add_answer(false, _, StopReason, _) ->
    {error, {empty_answer, StopReason}};
add_answer(true, Content, StopReason, Messages) ->
    {ok, completeness(StopReason), Messages ++ [#{role => <<"assistant">>, content => Content}]}.

completeness(<<"max_tokens">>) -> truncated;
completeness(_) -> complete.

has_text(Content) ->
    [Text || #{<<"type">> := <<"text">>, <<"text">> := Text} <- Content, Text =/= <<>>] =/= [].

env(Key) ->
    {ok, Value} = application:get_env(stream_chat, Key),
    Value.
