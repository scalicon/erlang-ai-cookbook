%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(multiagents_agent_coder).

-moduledoc "Step 2/3: writes code following the architect's plan.".

-behaviour(multiagents_agent_worker).

-export([system/0, prompt/1]).

-doc "Returns the system prompt of the coder role.".
-spec system() -> binary().
system() ->
    <<"You are an expert Erlang/OTP developer. Implement the given plan as clean, "
      "valid, compilable Erlang. Every new module must have valid -moduledoc."
      "Every exported function must have a -doc, -spec. "
      "If the task includes existing files, modify them: keep everything the "
      "task does not ask to change and always output the complete module. "
      "Output each module in its own ```erlang fenced block preceded by its file "
      "name, then a short summary of what was implemented. Always respond in "
      "English, including code comments.">>.

-doc "Builds the user message from the original task and the architect's plan.".
-spec prompt(Ctx :: multiagents_agent_worker:ctx()) -> iodata().
prompt(#{task := Task, plan := Plan}) ->
    [<<"Task:\n">>, Task, <<"\n\nImplementation plan:\n">>, Plan].
