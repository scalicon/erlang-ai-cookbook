%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(shell_stream_bot).

-moduledoc """
One streamed turn of a conversation with Claude, and the only place that calls the Anthropic SDK.

The answer arrives as a stream of events. Every fragment of text is handed to
the caller at once, and the SDK collects the events into the complete message.

The Messages API is stateless, so every request carries the whole conversation.
The caller keeps the history returned by `send/3` and passes it with the next
message.

The SDK itself reads `ANTHROPIC_API_KEY`. The model, `max_tokens` and
`recv_timeout` come from the `shell_stream_bot` application environment.
""".

-export([send/3]).

-type history() :: [#{role := binary(), content := binary() | [map()]}].

-type print() :: fun((Text :: binary()) -> term()).

-type completeness() :: complete | truncated.

-doc """
Sends `Message` together with `History` and calls `Print` with every fragment of the answer.

Returns when the answer has ended. `complete` means that the whole answer was
received, `truncated` that it was cut off at `max_tokens`. The returned history
includes the message and the answer.

An error can also come after some fragments were printed. The caller's history
stays valid and does not contain the message.
""".
-spec send(Message :: binary(), History :: history(), Print :: print()) ->
    {ok, completeness(), history()} | {error, term()}.
send(Message, History, Print) ->
    Messages = History ++ [#{role => <<"user">>, content => Message}],
    Client = anthropic_client:new(#{recv_timeout => env(recv_timeout)}),
    answer(request(Client, Messages, Print), Messages).

%% ================================
%% Internal functions
%% ================================

-doc "Streams the answer to the conversation and closes the client, also after a failure.".
-spec request(
    NewClient :: {ok, anthropic_client:client()} | {error, term()},
    Messages :: history(),
    Print :: print()
) ->
    {ok, map()} | {error, term()}.
request({ok, Client}, Messages, Print) ->
    try
        read_answer(open_stream(Client, Messages), Print)
    after
        anthropic_client:close(Client)
    end;
request({error, _} = Error, _, _) ->
    Error.

-doc "Sends the conversation to the Messages API and opens the stream of the answer.".
-spec open_stream(Client :: anthropic_client:client(), Messages :: history()) ->
    {ok, anthropic_message_stream:stream()} | {error, term()}.
open_stream(Client, Messages) ->
    anthropic_client_messages:stream(Client, #{
        model => env(model),
        max_tokens => env(max_tokens),
        messages => Messages
    }).

-doc "Reads the opened stream to its end and closes it, also after a failure.".
-spec read_answer(
    OpenedStream :: {ok, anthropic_message_stream:stream()} | {error, term()}, Print :: print()
) ->
    {ok, map()} | {error, term()}.
read_answer({ok, Stream}, Print) ->
    try
        read_events(Stream, Print)
    after
        anthropic_message_stream:close(Stream)
    end;
read_answer({error, _} = Error, _) ->
    Error.

-doc "Reads the events of the stream one by one and returns the complete message.".
-spec read_events(Stream :: anthropic_message_stream:stream(), Print :: print()) ->
    {ok, map()} | {error, term()}.
read_events(Stream, Print) ->
    handle_event(anthropic_message_stream:next(Stream), Stream, Print).

-doc """
Prints a fragment of text, skips any other event and reads on.

At the end of the stream returns the complete message collected by the SDK.
""".
-spec handle_event(
    Event :: {ok, map(), anthropic_message_stream:stream()} | eos | {error, term()},
    Stream :: anthropic_message_stream:stream(),
    Print :: print()
) ->
    {ok, map()} | {error, term()}.
handle_event({ok, #{type := text, text := Text}, NextStream}, _, Print) ->
    Print(Text),
    read_events(NextStream, Print);
handle_event({ok, _, NextStream}, _, Print) ->
    read_events(NextStream, Print);
handle_event(eos, Stream, _) ->
    anthropic_message_stream:get_final_message(Stream);
handle_event({error, _} = Error, _, _) ->
    Error.

-doc """
Turns the complete message or the failure into the result of `send/3`.

An HTTP error keeps the status and the body, which explain the failure, and
drops the response headers. An incomplete message is dropped, because its text
is already printed.
""".
-spec answer(Response :: {ok, map()} | {error, term()}, Messages :: history()) ->
    {ok, completeness(), history()} | {error, term()}.
answer({ok, #{<<"content">> := Content, <<"stop_reason">> := StopReason}}, Messages) ->
    add_answer(has_text(Content), Content, StopReason, Messages);
answer({error, {http_error, #{status := Status, body := Body}}}, _) ->
    {error, {http_error, Status, Body}};
answer({error, {incomplete_message, _}}, _) ->
    {error, incomplete_message};
answer({error, _} = Error, _) ->
    Error.

-doc """
Adds the answer to the conversation.

An answer without text is an error, because the API rejects a history with an
empty assistant message.
""".
-spec add_answer(
    HasText :: boolean(), Content :: [map()], StopReason :: binary(), Messages :: history()
) ->
    {ok, completeness(), history()} | {error, {empty_answer, binary()}}.
add_answer(false, _, StopReason, _) ->
    {error, {empty_answer, StopReason}};
add_answer(true, Content, StopReason, Messages) ->
    {ok, completeness(StopReason), Messages ++ [#{role => <<"assistant">>, content => Content}]}.

-doc "Tells from the stop reason whether the answer was cut off at `max_tokens`.".
-spec completeness(StopReason :: binary()) -> completeness().
completeness(<<"max_tokens">>) -> truncated;
completeness(_) -> complete.

-doc "Checks that the answer has at least one text block that is not empty.".
-spec has_text(Content :: [map()]) -> boolean().
has_text(Content) ->
    [Text || #{<<"type">> := <<"text">>, <<"text">> := Text} <- Content, Text =/= <<>>] =/= [].

-doc "Returns a setting from the application environment.".
-spec env(Key :: model | max_tokens | recv_timeout) -> term().
env(Key) ->
    {ok, Value} = application:get_env(shell_stream_bot, Key),
    Value.
