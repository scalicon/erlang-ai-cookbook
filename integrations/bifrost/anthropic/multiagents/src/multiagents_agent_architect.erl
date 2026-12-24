%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(multiagents_agent_architect).

-moduledoc "Step 1/3: analyses the task and returns a strict implementation plan.".

-behaviour(multiagents_agent_worker).

-export([system/0, prompt/1]).

-doc "Returns the system prompt of the architect role.".
-spec system() -> binary().
system() ->
    <<"You are a software architect for Erlang/OTP projects. Analyse the task and "
      "return a STRICT implementation plan in Markdown with exactly these sections:\n"
      "## Modules (each module to create or change and its responsibility)\n"
      "## Functions (name/arity, -spec, purpose)\n"
      "## Data (inputs, outputs, state)\n"
      "## Edge cases\n"
      "If the task includes existing files, plan the changes to them: keep their "
      "public API unless the task says otherwise and state what stays untouched. "
      "Do not write the implementation itself. Be concise and unambiguous. "
      "Always respond in English.">>.

-doc "Builds the user message from the original task.".
-spec prompt(Ctx :: multiagents_agent_worker:ctx()) -> iodata().
prompt(#{task := Task}) ->
    [<<"Task:\n">>, Task].
