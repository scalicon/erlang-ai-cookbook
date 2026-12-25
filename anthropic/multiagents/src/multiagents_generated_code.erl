%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(multiagents_generated_code).

-moduledoc """
Extracts modules from the LLM response, writes them to `_checkout/anthropic/multiagents/*.erl`,
compiles and loads them into the running node (hot code loading).

WARNING: this executes unreviewed LLM code with the node's privileges.
""".

-export([dir/0, install/1]).

-export_type([outcome/0]).

-define(DIR, "_checkout/anthropic/multiagents").

-type outcome() :: {loaded, module()} | {error, file:filename(), term()}.

-doc "Returns the directory for generated modules and saved results, relative to the working directory.".
-spec dir() -> file:filename().
dir() ->
    ?DIR.

-doc """
Installs every `erlang` fenced block of `Markdown` that contains `-module(...)`.

Blocks without a module attribute (shell usage examples etc.) are skipped.
""".
-spec install(Markdown :: binary()) -> [outcome()].
install(Markdown) ->
    install_blocks(
        re:run(Markdown, "```erlang\\R(.*?)```", [global, dotall, {capture, [1], binary}])
    ).

install_blocks({match, Blocks}) ->
    lists:filtermap(fun install_block/1, Blocks);
install_blocks(nomatch) ->
    [].

install_block([Source]) ->
    write_module(
        re:run(Source, "^-module\\(\\s*([a-z][a-zA-Z0-9_]*)\\s*\\)", [
            multiline, {capture, [1], list}
        ]),
        Source
    ).

write_module({match, [Name]}, Source) ->
    Module = list_to_atom(Name),
    Path = filename:join(?DIR, Name ++ ".erl"),
    ok = filelib:ensure_dir(Path),
    ok = file:write_file(Path, Source),
    {true, load(code:which(Module), Path)};
write_module(nomatch, _) ->
    false.

%% Never let the LLM replace an existing module (multiagents_agent_orchestrator, lists, ...):
%% only modules previously loaded from the generated directory may be reloaded.
load(Existing, Path) when Existing =:= non_existing; Existing =:= Path ->
    loaded(compile:file(Path, [binary, return_errors]), Path);
load(Existing, Path) ->
    {error, Path, {module_already_exists, Existing}}.

loaded({ok, Module, Binary}, Path) ->
    code:purge(Module),
    {module, Module} = code:load_binary(Module, Path, Binary),
    {loaded, Module};
loaded({error, Errors, _}, Path) ->
    {error, Path, Errors}.
