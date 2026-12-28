%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(pid_to_pid_chat).

-moduledoc """
One side of the dialogue: a `gen_server` with its own Claude chat.

The same module runs as `alpha` and as `beta`. A message from the other process
is a user message in the chat, and the answer of Claude goes back as an Erlang
message, without a coordinator in between. Each process keeps only its own
history, which lasts for one dialogue.

The listener of the dialogue receives:

- `{reply, Ref, Name, Pid, Text}` for every reply;
- `{finished, Ref}` after the last one;
- `{failed, Ref, Name, Reason}` when a request has failed, which ends the dialogue.
""".

-behaviour(gen_server).

-export([start_link/1, join/3, tell/4]).

-export([init/1, handle_call/3, handle_cast/2]).

-type state() :: #{
    name := pid_to_pid_role:name(),
    dialogue := none | {reference(), Listener :: pid()},
    history := pid_to_pid_llm_client:history()
}.

-doc "Starts a process registered under the name `Name`.".
-spec start_link(Name :: pid_to_pid_role:name()) -> gen_server:start_ret().
start_link(Name) ->
    gen_server:start_link({local, Name}, ?MODULE, Name, []).

-doc """
Makes the process join the dialogue `Ref` with an empty history.

Waits until a request that is already running has ended. Messages of earlier
dialogues are ignored from then on.
""".
-spec join(Name :: pid_to_pid_role:name(), Ref :: reference(), Listener :: pid()) -> ok.
join(Name, Ref, Listener) ->
    gen_server:call(Name, {join, Ref, Listener}, infinity).

-doc """
Sends `Text` to the process and returns immediately.

`RepliesLeft` is the number of replies left in the dialogue, including the reply
to this message.
""".
-spec tell(
    Name :: pid_to_pid_role:name(),
    Ref :: reference(),
    Text :: binary(),
    RepliesLeft :: pos_integer()
) -> ok.
tell(Name, Ref, Text, RepliesLeft) ->
    gen_server:cast(Name, {tell, Ref, Text, RepliesLeft}).

-doc "Starts outside of any dialogue.".
-spec init(Name :: pid_to_pid_role:name()) -> {ok, state()}.
init(Name) ->
    {ok, #{name => Name, dialogue => none, history => []}}.

-doc "Joins a new dialogue and forgets the previous one.".
-spec handle_call(
    Request :: {join, reference(), pid()}, From :: gen_server:from(), State :: state()
) -> {reply, ok, state()}.
handle_call({join, Ref, Listener}, _, State) ->
    {reply, ok, State#{dialogue := {Ref, Listener}, history := []}}.

-doc """
Asks Claude for a reply to the message and passes it to the other process.

The request blocks only this process. A message of another dialogue is ignored.
""".
-spec handle_cast(
    Request :: {tell, reference(), binary(), pos_integer()}, State :: state()
) -> {noreply, state()}.
handle_cast(
    {tell, Ref, Text, RepliesLeft},
    #{name := Name, dialogue := {Ref, Listener}, history := History} = State
) ->
    Result = pid_to_pid_llm_client:chat(pid_to_pid_role:system(Name), Text, History),
    {noreply, State#{history := handle_answer(Result, Name, Ref, Listener, RepliesLeft, History)}};
handle_cast({tell, _, _, _}, State) ->
    {noreply, State}.

%% ================================
%% Internal functions
%% ================================

-doc """
Reports the reply to the listener, passes it on and returns the new history.

After a failed request reports the reason, which ends the dialogue, and returns
the history as it was before the request.
""".
-spec handle_answer(
    Result :: {ok, binary(), pid_to_pid_llm_client:history()} | {error, term()},
    Name :: pid_to_pid_role:name(),
    Ref :: reference(),
    Listener :: pid(),
    RepliesLeft :: pos_integer(),
    History :: pid_to_pid_llm_client:history()
) -> pid_to_pid_llm_client:history().
handle_answer({ok, Reply, NewHistory}, Name, Ref, Listener, RepliesLeft, _) ->
    Listener ! {reply, Ref, Name, self(), Reply},
    pass_on(Name, Ref, Listener, Reply, RepliesLeft - 1),
    NewHistory;
handle_answer({error, Reason}, Name, Ref, Listener, _, History) ->
    Listener ! {failed, Ref, Name, Reason},
    History.

-doc """
Sends the reply to the other process, or tells the listener that the dialogue has
finished when no replies are left.
""".
-spec pass_on(
    Name :: pid_to_pid_role:name(),
    Ref :: reference(),
    Listener :: pid(),
    Reply :: binary(),
    RepliesLeft :: non_neg_integer()
) -> ok.
pass_on(_, Ref, Listener, _, 0) ->
    Listener ! {finished, Ref},
    ok;
pass_on(Name, Ref, _, Reply, RepliesLeft) ->
    tell(pid_to_pid_role:peer(Name), Ref, Reply, RepliesLeft).
