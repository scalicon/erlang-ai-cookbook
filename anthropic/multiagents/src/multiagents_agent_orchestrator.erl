%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(multiagents_agent_orchestrator).

-moduledoc """
Pipeline coordinator.

A `gen_statem` with the states `idle`, `multiagents_agent_architect`, `multiagents_agent_coder` and
`multiagents_agent_refactor`: the state name is the agent the orchestrator is waiting for.
Each agent is monitored while it works, so an API error, a crash or a timeout
is reported with the failed step and the orchestrator returns to `idle`.
""".

-behaviour(gen_statem).

-export([start_link/0, run/4]).
-export([init/1, callback_mode/0, handle_event/4]).

%% How long to wait for one step; leaves headroom over recv_timeout and SDK retries.
-define(STEP_TIMEOUT, 15 * 60 * 1000).

-type state() :: idle | multiagents_agent_worker:agent().
-type data() ::
    undefined
    | #{
        ref := reference(),
        caller := pid(),
        gl := pid(),
        ctx := multiagents_agent_worker:ctx(),
        mon => reference()
    }.

-doc "Starts the orchestrator registered as `multiagents_agent_orchestrator`.".
-spec start_link() -> gen_statem:start_ret().
start_link() ->
    gen_statem:start_link({local, ?MODULE}, ?MODULE, [], []).

-doc """
Starts a pipeline run for `Task`.

`Files` are `{Path, Content}` pairs of existing files; their contents are
appended to the task, so every agent sees them. Progress is printed to
`GroupLeader` and the final result is sent to `Caller` as
`{multiagents, Ref, Result}`. Returns `{error, {busy, Step}}` while another
run is in progress.
""".
-spec run(
    Task :: binary(),
    Files :: [{Path :: file:name_all(), Content :: binary()}],
    Caller :: pid(),
    GroupLeader :: pid()
) -> {ok, reference()} | {error, {busy, multiagents_agent_worker:agent()}}.
run(Task, Files, Caller, GroupLeader) ->
    gen_statem:call(?MODULE, {run, Task, Files, Caller, GroupLeader}).

-doc "All states are handled by `handle_event/4`.".
-spec callback_mode() -> handle_event_function.
callback_mode() ->
    handle_event_function.

-doc "Starts in the `idle` state with no run data.".
-spec init(Args :: []) -> {ok, idle, undefined}.
init([]) ->
    {ok, idle, undefined}.

-doc """
Drives the pipeline: accepts a task when idle, moves to the next agent on a
successful result and finishes the run on an error, an agent crash or a
step timeout.
""".
-spec handle_event(
    EventType :: gen_statem:event_type(), Event :: term(), State :: state(), Data :: data()
) -> gen_statem:event_handler_result(state()).
handle_event({call, From}, {run, Task, Files, Caller, GL}, idle, _) ->
    Ref = make_ref(),
    Ctx = #{task => iolist_to_binary([Task | attachments(Files)])},
    Data = #{ref => Ref, caller => Caller, gl => GL, ctx => Ctx},
    log(GL, "\e[1m[ORCHESTRATOR]\e[0m Task accepted: ~ts", [Task]),
    lists:foreach(
        fun({Path, _}) -> log(GL, "\e[1m[ORCHESTRATOR]\e[0m Attached file: ~ts", [Path]) end,
        Files
    ),
    dispatch(multiagents_agent_architect, Data, [{reply, From, {ok, Ref}}]);
handle_event({call, From}, {run, _, _, _, _}, Step, _) ->
    {keep_state_and_data, [{reply, From, {error, {busy, Step}}}]};
handle_event(
    info,
    {agent_result, Ref, {ok, Output}},
    Step,
    #{ref := Ref, mon := Mon, gl := GL, ctx := Ctx} = Data
) ->
    demonitor(Mon, [flush]),
    log(GL, "\e[32m[~s DONE]\e[0m ~b bytes", [info(tag, Step), byte_size(Output)]),
    advance(info(next, Step), Output, Data#{ctx := Ctx#{info(key, Step) => Output}});
handle_event(info, {agent_result, Ref, {error, Reason}}, Step, #{ref := Ref, mon := Mon} = Data) ->
    demonitor(Mon, [flush]),
    fail(Step, Reason, Data);
handle_event(info, {'DOWN', Mon, process, _, Reason}, Step, #{mon := Mon} = Data) ->
    fail(Step, {agent_crashed, Reason}, Data);
handle_event(state_timeout, step, Step, #{mon := Mon} = Data) ->
    %% The agent is stuck in an API call: kill it, the supervisor starts a fresh one.
    demonitor(Mon, [flush]),
    exit(whereis(Step), kill),
    fail(Step, timeout, Data);
%% Stale results and monitor messages of a run that has already finished.
handle_event(info, _, _, _) ->
    keep_state_and_data.

%% --- internal ---

dispatch(Agent, #{ref := Ref, gl := GL, ctx := Ctx} = Data, Actions) ->
    log(GL, "\e[36m[~s]\e[0m ~s", [info(label, Agent), info(progress, Agent)]),
    %% If the agent is not running, the monitor delivers 'DOWN' with noproc right away.
    Mon = monitor(process, Agent),
    gen_server:cast(Agent, {run, self(), Ref, Ctx}),
    {next_state, Agent, Data#{mon => Mon}, [{state_timeout, ?STEP_TIMEOUT, step} | Actions]}.

%% The files become part of the task text, so every agent receives them unchanged.
attachments([]) ->
    [];
attachments(Files) ->
    [
        <<"\n\nExisting files. Update them instead of starting from scratch:\n">>
        | [[<<"\n## ">>, Path, <<"\n```\n">>, Content, <<"\n```\n">>] || {Path, Content} <- Files]
    ].

advance(done, Output, Data) ->
    finish({ok, Output}, Data);
advance(Next, _, Data) ->
    dispatch(Next, Data, []).

fail(Step, Reason, #{gl := GL} = Data) ->
    log(GL, "\e[31m[ORCHESTRATOR] Failed at step ~s:\e[0m ~0tp", [info(label, Step), Reason]),
    finish({error, {Step, Reason}}, Data).

finish({ok, Final} = Result, #{gl := GL} = Data) ->
    log(GL, "\e[1m[ORCHESTRATOR]\e[0m Done. Result saved to ~ts~n~n~ts", [save(Final), Final]),
    hot_load(Final, GL),
    reply(Result, Data);
finish({error, _} = Result, Data) ->
    reply(Result, Data).

reply(Result, #{ref := Ref, caller := Caller}) ->
    Caller ! {multiagents, Ref, Result},
    {next_state, idle, undefined}.

save(Final) ->
    Name = lists:concat(["result_", erlang:system_time(second), ".md"]),
    Path = filename:join(multiagents_generated_code:dir(), Name),
    ok = filelib:ensure_dir(Path),
    ok = file:write_file(Path, Final),
    Path.

hot_load(Final, GL) ->
    %% A loader failure must not take the orchestrator down.
    try multiagents_generated_code:install(Final) of
        Outcomes -> lists:foreach(fun(Outcome) -> log_outcome(GL, Outcome) end, Outcomes)
    catch
        Class:Reason -> log(GL, "\e[31m[HOT LOAD]\e[0m ~0tp", [{Class, Reason}])
    end.

log_outcome(GL, {loaded, Module}) ->
    log(GL, "\e[32m[HOT LOAD]\e[0m module ~s loaded, ready to call", [Module]);
log_outcome(GL, {error, Path, Reason}) ->
    log(GL, "\e[31m[HOT LOAD]\e[0m ~ts not loaded: ~0tp", [Path, Reason]).

step(multiagents_agent_architect) ->
    #{key => plan, next => multiagents_agent_coder, label => "1/3 Architect", tag => "ARCHITECT",
      progress => "Analysing the task..."};
step(multiagents_agent_coder) ->
    #{key => code, next => multiagents_agent_refactor, label => "2/3 Coder", tag => "CODER",
      progress => "Writing code..."};
step(multiagents_agent_refactor) ->
    #{key => final, next => done, label => "3/3 Refactor", tag => "REFACTOR",
      progress => "Reviewing and improving..."}.

info(Field, Agent) ->
    maps:get(Field, step(Agent)).

log(GL, Format, Args) ->
    io:format(GL, Format ++ "~n", Args).
