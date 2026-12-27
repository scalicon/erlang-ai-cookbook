%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(chat_cli).

-moduledoc """
Terminal front end of the chat.

Reads a message, prints the answer and asks for the next message. The history
lives in the arguments of the loop, so it lasts as long as the node.

Messages are typed in the line editor of the Erlang shell, which protects the
prompt, moves the cursor with the arrow keys and accepts several lines.
""".

-export([main/0, start/0, collect_message/2]).

-doc "Starts the application and opens the chat in the line editor of the terminal.".
-spec main() -> ok | {error, already_started | enotsup}.
main() ->
    {ok, _} = application:ensure_all_started(chat),
    application:set_env([
        {stdlib, [
            {shell_slogan, ""},
            {shell_keymap, #{normal => keys()}},
            {shell_multiline_prompt, ""}
        ]}
    ]),
    shell:start_interactive({?MODULE, start, []}).

-doc "Starts the chat process. Called by the terminal driver, which serves its input and output.".
-spec start() -> pid().
start() ->
    spawn_link(fun run/0).

-doc """
Takes everything typed before Enter as one message, with its line breaks.

Callback of the `get_until` I/O request; `io:get_line/1` would return only the
first line.
""".
-spec collect_message(Continuation :: term(), Input :: string() | eof) ->
    {done, string() | eof, []}.
collect_message(_, Input) ->
    {done, Input, []}.

%% ================================
%% Internal functions
%% ================================

%% Shift+Enter arrives as Esc Enter, which starts a new line by default. Ctrl-J
%% does the same in terminals that do not distinguish Shift+Enter from Enter.
%% The other keys call tools for Erlang code, useless in a chat.
keys() ->
    #{
        "\n" => new_line,
        "\^O" => none,
        "\eo" => none,
        "\eh" => none,
        "\er" => none
    }.

%% Runs until `/exit`. The process waits for the node to stop, because the
%% terminal driver reports the end of a shell process as an error.
run() ->
    io:setopts([{encoding, unicode}, {expand_fun, fun insert_tab/1}]),
    read_message([]),
    init:stop(),
    timer:sleep(infinity).

%% Tab inserts spaces instead of completing Erlang names.
insert_tab(_) ->
    {yes, "    ", []}.

read_message(History) ->
    io:nl(),
    Request = {get_until, unicode, "You> ", ?MODULE, collect_message, []},
    handle_input(io:request(standard_io, Request), History).

handle_input(Input, History) when is_list(Input) ->
    handle_message(string:trim(Input), History);
handle_input(_, _) ->
    io:nl().

handle_message("", History) ->
    read_message(History);
handle_message("/exit", _) ->
    ok;
handle_message(Message, History) ->
    io:put_chars("\nClaude> "),
    Result = chat:send(unicode:characters_to_binary(Message), History),
    read_message(print_answer(Result, History)).

%% Returns the history for the next message.
print_answer({ok, complete, Text, NewHistory}, _) ->
    io:format("~ts~n", [Text]),
    NewHistory;
print_answer({ok, truncated, Text, NewHistory}, _) ->
    io:format("~ts~n[The answer was cut off at max_tokens]~n", [Text]),
    NewHistory;
print_answer({error, Reason}, History) ->
    io:format("[Failed: ~0tp]~n[The message is not in the history, send it again]~n", [Reason]),
    History.
