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
""".

-export([main/0, tasks/0]).

-doc "Starts the application, runs the question loop and opens the Erlang shell.".
-spec main() -> ok | {error, term()}.
main() ->
    io:setopts([{encoding, unicode}]),
    {ok, _} = application:ensure_all_started(multiagents),
    tasks(),
    shell:start_interactive().

-doc """
Runs the question loop until an empty task or the end of input, then returns.

Called from the Erlang shell, it goes back to the questions without stopping
the node, so the loaded modules stay available.
""".
-spec tasks() -> ok.
tasks() ->
    task(),
    io:format(
        "Erlang shell: generated modules are loaded.~n"
        "  multiagents_agent_cli:tasks().  asks for more tasks~n"
        "  q().                            stops the node~n"
    ).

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

ask(Prompt) ->
    answer(io:get_line(Prompt)).

answer(Line) when is_list(Line) ->
    string:trim(Line);
answer(_) ->
    eof.

filenames(Line) ->
    [File || Part <- string:split(Line, ",", all), File <- [string:trim(Part)], File =/= ""].
