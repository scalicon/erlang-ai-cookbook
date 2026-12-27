%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(multiagents_agent_cli).

-moduledoc """
Question-and-answer front end, for running the pipeline without typing Erlang.

Asks for a task and whether to include files, starts `multiagents:run/1`
or `multiagents:run/2` and waits for the result before asking again. An
empty task or the end of input leaves the loop and opens an Erlang shell on the
same node, so the modules loaded by the pipeline can be called right away.
`tasks/0` returns from that shell to the question loop; `q().` ends the node.

Answers are typed in the line editor of the Erlang shell, which protects the
prompt, moves the cursor with the arrow keys and accepts several lines.
""".

-export([main/0, start/0, tasks/0, collect_answer/2]).

-doc """
Starts the application and opens the questions in the line editor of the terminal.

Shift+Enter arrives as Esc Enter, which starts a new line by default. Ctrl-J is
set to do the same for terminals that do not distinguish Shift+Enter from Enter.
""".
-spec main() -> ok | {error, already_started | enotsup}.
main() ->
    {ok, _} = application:ensure_all_started(multiagents),
    application:set_env([
        {stdlib, [{shell_slogan, ""}, {shell_keymap, #{normal => #{"\n" => new_line}}}]}
    ]),
    shell:start_interactive({?MODULE, start, []}).

-doc """
Starts the process that runs the question loop and then becomes the Erlang shell.

Called by the terminal driver, which serves the input and output of the process.
""".
-spec start() -> pid().
start() ->
    spawn_link(fun ask_then_open_shell/0).

-doc """
Runs the question loop until an empty task or the end of input, then returns.

Called from the Erlang shell, it goes back to the questions without stopping
the node, so the loaded modules stay available.
""".
-spec tasks() -> ok.
tasks() ->
    with_question_editor(fun task/0),
    io:format(
        "Erlang shell: generated modules are loaded.~n"
        "  multiagents_agent_cli:tasks().  asks for more tasks~n"
        "  q().                            stops the node~n"
    ).

-doc """
Takes everything typed before Enter as one answer, with its line breaks.

Callback of the `get_until` I/O request; `io:get_line/1` would return only the
first line.
""".
-spec collect_answer(Continuation :: term(), Input :: string() | eof) ->
    {done, string() | eof, []}.
collect_answer(_, Input) ->
    {done, Input, []}.

-doc "Runs the question loop, then serves the Erlang shell in the same process.".
-spec ask_then_open_shell() -> no_return().
ask_then_open_shell() ->
    io:setopts([{encoding, unicode}]),
    tasks(),
    shell:server(false, false).

-doc """
Runs `Questions` with the line editor set up for plain text.

Answers stay out of the history of the Erlang shell, Tab inserts spaces and the
next lines of an answer are indented without a prompt. The settings of the
Erlang shell are restored afterwards.
""".
-spec with_question_editor(Questions :: fun(() -> ok)) -> ok.
with_question_editor(Questions) ->
    QuestionOpts = #{expand_fun => fun insert_tab/1, line_history => false},
    ShellOpts = [Opt || {Key, _} = Opt <- io:getopts(), is_map_key(Key, QuestionOpts)],
    ShellPrompt = application:get_env(stdlib, shell_multiline_prompt, default),
    io:setopts(maps:to_list(QuestionOpts)),
    application:set_env(stdlib, shell_multiline_prompt, ""),
    try
        Questions()
    after
        application:set_env(stdlib, shell_multiline_prompt, ShellPrompt),
        io:setopts(ShellOpts)
    end.

-doc "Makes Tab insert spaces instead of completing Erlang names.".
-spec insert_tab(TextBeforeCursor :: string()) -> {yes, string(), []}.
insert_tab(_) ->
    {yes, "    ", []}.

task() ->
    task(ask("\nTask (empty line for Erlang shell)> ")).

task(Task) when Task =:= eof; Task =:= "" ->
    ok;
task(Task) ->
    choose(Task).

choose(Task) ->
    Question =
        "Include files in the request?\n"
        "  1) No\n"
        "  2) Enter filenames separated by commas\n"
        "> ",
    choose(Task, ask(Question)).

choose(_, eof) ->
    ok;
choose(Task, Answer) when Answer =:= "1"; Answer =:= "" ->
    started(multiagents:run(Task));
choose(Task, "2") ->
    named(Task, ask("Filenames> "));
choose(Task, _) ->
    io:format("Answer 1 or 2.~n"),
    choose(Task).

named(_, eof) ->
    ok;
named(Task, Line) ->
    Files = filenames(Line),
    attach(Task, Files, [File || File <- Files, not filelib:is_regular(File)]).

attach(Task, [], _) ->
    io:format("No filenames were given.~n"),
    choose(Task);
attach(Task, Files, []) ->
    started(multiagents:run(Task, Files));
attach(Task, _, Missing) ->
    lists:foreach(fun(File) -> io:format("File does not exist: ~ts~n", [File]) end, Missing),
    choose(Task).

%% The orchestrator prints the progress, the result and any failed step itself.
started({ok, Ref}) ->
    wait(Ref, monitor(process, multiagents_agent_orchestrator)),
    task();
started({error, Reason}) ->
    io:format("The pipeline was not started: ~0tp~n", [Reason]),
    task().

wait(Ref, Mon) ->
    receive
        {multiagents, Ref, _} -> demonitor(Mon, [flush]);
        {'DOWN', Mon, process, _, Reason} -> io:format("Orchestrator stopped: ~0tp~n", [Reason])
    end.

-doc "Prints `Prompt` and returns the typed answer without surrounding whitespace.".
-spec ask(Prompt :: string()) -> string() | eof.
ask(Prompt) ->
    Request = {get_until, unicode, Prompt, ?MODULE, collect_answer, []},
    answer(io:request(standard_io, Request)).

answer(Line) when is_list(Line) ->
    string:trim(Line);
answer(_) ->
    eof.

filenames(Line) ->
    [File || Part <- string:split(Line, ",", all), File <- [string:trim(Part)], File =/= ""].
