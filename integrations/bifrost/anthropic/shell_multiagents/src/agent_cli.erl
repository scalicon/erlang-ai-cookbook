%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(agent_cli).

-moduledoc """
Question-and-answer front end, for running the pipeline without typing Erlang.

Asks for a task and whether to include files, starts `agent_pipeline:run/1`
or `agent_pipeline:run/2` and waits for the result before asking again. An
empty task or the end of input quits.
""".

-export([main/0]).

-doc "Starts the application, runs the question loop and halts the node.".
-spec main() -> no_return().
main() ->
    io:setopts([{encoding, unicode}]),
    {ok, _} = application:ensure_all_started(agent_pipeline),
    task(),
    halt().

task() ->
    task(ask("\nTask (empty line to quit)> ")).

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
    started(agent_pipeline:run(Task));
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
    started(agent_pipeline:run(Task, Files));
attach(Task, _, Missing) ->
    lists:foreach(fun(File) -> io:format("File does not exist: ~ts~n", [File]) end, Missing),
    choose(Task).

%% The orchestrator prints the progress, the result and any failed step itself.
started({ok, Ref}) ->
    wait(Ref, monitor(process, agent_orchestrator)),
    task();
started({error, Reason}) ->
    io:format("The pipeline was not started: ~0tp~n", [Reason]),
    task().

wait(Ref, Mon) ->
    receive
        {agent_pipeline, Ref, _} -> demonitor(Mon, [flush]);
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
