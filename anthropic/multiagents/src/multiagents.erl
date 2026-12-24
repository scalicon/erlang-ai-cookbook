%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(multiagents).

-moduledoc "Public API of the pipeline, meant to be called from the Erlang shell.".

-export([run/1, run/2]).

-type error() ::
    bad_task
    | {busy, multiagents_agent_worker:agent()}
    | {file_error, file:name_all(), file:posix() | badarg | terminated | system_limit}.

-doc """
Starts the pipeline for `Task` and returns immediately.

Progress and the result are printed to the shell, and the calling process
receives `{multiagents, Ref, {ok, Binary} | {error, {Step, Reason}}}`.
""".
-spec run(Task :: unicode:chardata()) -> {ok, reference()} | {error, error()}.
run(Task) ->
    run(Task, []).

-doc """
Same as `run/1`, but first reads `Files` and attaches their contents to the
prompt of every agent, so existing modules can be updated instead of being
rewritten from scratch.

Nothing is started if a file cannot be read:
`{error, {file_error, Path, Reason}}` is returned instead.
""".
-spec run(Task :: unicode:chardata(), Files :: [file:name_all()]) ->
    {ok, reference()} | {error, error()}.
run(Task, Files) ->
    start(unicode:characters_to_binary(Task), read_files(Files, [])).

start(Task, {ok, Files}) when is_binary(Task), Task =/= <<>> ->
    multiagents_agent_orchestrator:run(Task, Files, self(), group_leader());
start(_, {error, _} = Error) ->
    Error;
start(_, _) ->
    {error, bad_task}.

read_files([], Acc) ->
    {ok, lists:reverse(Acc)};
read_files([Path | Rest], Acc) ->
    add_file(file:read_file(Path), Path, Rest, Acc).

add_file({ok, Content}, Path, Rest, Acc) ->
    read_files(Rest, [{Path, Content} | Acc]);
add_file({error, Reason}, Path, _, _) ->
    {error, {file_error, Path, Reason}}.
