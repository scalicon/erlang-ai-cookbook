%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(pid_to_pid).

-moduledoc "Public API: starts a dialogue between `alpha` and `beta` and follows it to the end.".

-export([talk/2]).

-type print() :: fun((Name :: pid_to_pid_role:name(), Pid :: pid(), Text :: binary()) -> term()).

-doc """
Gives `Topic` to `alpha` and calls `Print` with every reply of both processes.

Both processes start the dialogue with an empty history and remember it to the end.

Returns when the number of replies set by `replies` in the application environment
is reached. After a failed request or a crash of one of the processes the dialogue
ends with an error that names the process.
""".
-spec talk(Topic :: binary(), Print :: print()) ->
    ok | {error, {pid_to_pid_role:name(), Reason :: term()}}.
talk(Topic, Print) ->
    {ok, Replies} = application:get_env(pid_to_pid, replies),
    Ref = make_ref(),
    ok = pid_to_pid_chat:join(alpha, Ref, self()),
    ok = pid_to_pid_chat:join(beta, Ref, self()),
    Monitors = {monitor(process, alpha), monitor(process, beta)},
    ok = pid_to_pid_chat:tell(alpha, Ref, Topic, Replies),
    Result = follow(Ref, Monitors, Print),
    stop_monitoring(Monitors),
    Result.

%% ================================
%% Internal functions
%% ================================

-doc """
Receives the messages of the dialogue `Ref` until it ends and prints the replies.

`Monitors` are the monitors of `alpha` and `beta`, which report a crash.
""".
-spec follow(
    Ref :: reference(), Monitors :: {Alpha :: reference(), Beta :: reference()}, Print :: print()
) ->
    ok | {error, {pid_to_pid_role:name(), Reason :: term()}}.
follow(Ref, {Alpha, Beta} = Monitors, Print) ->
    receive
        {reply, Ref, Name, Pid, Text} ->
            Print(Name, Pid, Text),
            follow(Ref, Monitors, Print);
        {finished, Ref} ->
            ok;
        {failed, Ref, Name, Reason} ->
            {error, {Name, Reason}};
        {'DOWN', Alpha, process, _, Reason} ->
            {error, {alpha, {crashed, Reason}}};
        {'DOWN', Beta, process, _, Reason} ->
            {error, {beta, {crashed, Reason}}}
    end.

-doc "Removes both monitors together with their messages that have already arrived.".
-spec stop_monitoring(Monitors :: {Alpha :: reference(), Beta :: reference()}) -> true.
stop_monitoring({Alpha, Beta}) ->
    demonitor(Alpha, [flush]),
    demonitor(Beta, [flush]).
