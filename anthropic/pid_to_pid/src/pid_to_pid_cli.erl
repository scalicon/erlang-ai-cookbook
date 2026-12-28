%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(pid_to_pid_cli).

-moduledoc """
Terminal front end: asks for a topic, prints the dialogue and asks for the next topic.

Every topic is a separate dialogue with its own history.

Topics are typed in the line editor of the Erlang shell, which protects the
prompt, moves the cursor with the arrow keys and accepts several lines.
""".

-export([main/0, start/0, collect_topic/2]).

-doc "Starts the application and opens the topic prompt in the line editor of the terminal.".
-spec main() -> ok | {error, already_started | enotsup}.
main() ->
    {ok, _} = application:ensure_all_started(pid_to_pid),
    application:set_env([
        {stdlib, [
            {shell_slogan, ""},
            {shell_keymap, #{normal => #{"\n" => new_line}}},
            {shell_multiline_prompt, ""}
        ]}
    ]),
    shell:start_interactive({?MODULE, start, []}).

-doc "Starts the prompt process. Called by the terminal driver, which serves its input and output.".
-spec start() -> pid().
start() ->
    spawn_link(fun run/0).

-doc """
Takes everything typed before Enter as one topic, with its line breaks.

Callback of the `get_until` I/O request; `io:get_line/1` would return only the
first line.
""".
-spec collect_topic(Continuation :: term(), Input :: string() | eof) ->
    {done, string() | eof, []}.
collect_topic(_, Input) ->
    {done, Input, []}.

%% ================================
%% Internal functions
%% ================================

-doc """
Asks for topics until `/exit` and stops the node.

The process waits for the node to stop, because the terminal driver reports the
end of a shell process as an error.
""".
-spec run() -> no_return().
run() ->
    io:setopts([{encoding, unicode}, {expand_fun, fun insert_tab/1}]),
    read_topic(),
    init:stop(),
    timer:sleep(infinity).

-doc "Makes Tab insert spaces instead of completing Erlang names.".
-spec insert_tab(TextBeforeCursor :: string()) -> {yes, string(), []}.
insert_tab(_) ->
    {yes, "    ", []}.

-doc "Asks for the next topic. Returns on `/exit` or when the input is closed.".
-spec read_topic() -> ok.
read_topic() ->
    io:nl(),
    Request = {get_until, unicode, "Topic> ", ?MODULE, collect_topic, []},
    handle_input(io:request(standard_io, Request)).

-doc "Handles the typed text, or stops asking when the input is closed.".
-spec handle_input(Input :: string() | eof | {error, term()}) -> ok.
handle_input(Input) when is_list(Input) ->
    handle_topic(string:trim(Input));
handle_input(_) ->
    io:nl().

-doc """
Runs the dialogue about the topic and asks for the next one.

Skips an empty topic and stops asking on `/exit`.
""".
-spec handle_topic(Topic :: string()) -> ok.
handle_topic("") ->
    read_topic();
handle_topic("/exit") ->
    ok;
handle_topic(Topic) ->
    print_result(pid_to_pid:talk(unicode:characters_to_binary(Topic), fun print_reply/3)),
    read_topic().

-doc "Prints a reply with the name, the PID and the role of its process.".
-spec print_reply(Name :: pid_to_pid_role:name(), Pid :: pid(), Text :: binary()) -> ok.
print_reply(Name, Pid, Text) ->
    io:format("~n~s ~p ~s> ~ts~n", [Name, Pid, pid_to_pid_role:title(Name), Text]).

-doc "Prints that the dialogue has ended, or which process has failed and why.".
-spec print_result(Result :: ok | {error, {pid_to_pid_role:name(), Reason :: term()}}) -> ok.
print_result(ok) ->
    io:put_chars("\n[The dialogue has ended]\n");
print_result({error, {Name, Reason}}) ->
    io:format("~n[~s failed: ~0tp]~n", [Name, Reason]).
