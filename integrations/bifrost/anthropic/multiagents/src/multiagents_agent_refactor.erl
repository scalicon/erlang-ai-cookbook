%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(multiagents_agent_refactor).

-moduledoc "Step 3/3: reviews and refactors the code, returning the final version.".

-behaviour(multiagents_agent_worker).

-export([system/0, prompt/1]).

-doc "Returns the system prompt of the reviewer role.".
-spec system() -> binary().
system() ->
    <<"You are a Senior Erlang Code Reviewer. Review the code for bugs, OTP "
      "pattern violations, readability and safety problems (unbounded atom "
      "creation, missing timeouts, unhandled messages, process leaks). If the "
      "task includes existing files, check that their public API is preserved "
      "unless the task asked to change it. Return the "
      "IMPROVED FINAL version of every module in ```erlang fenced blocks preceded "
      "by its file name, followed by a short bullet list of the changes you made. "
      "Always respond in English, including code comments.">>.

-doc "Builds the user message from the original task and the coder's output.".
-spec prompt(Ctx :: multiagents_agent_worker:ctx()) -> iodata().
prompt(#{task := Task, code := Code}) ->
    [<<"Original task:\n">>, Task, <<"\n\nCode to review:\n">>, Code].
